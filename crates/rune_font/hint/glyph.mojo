# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/glyph.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hinted glyph loading: `HintLoader` (phantom points, simple and composite glyphs), `run_glyph_vm`
(per-glyph bytecode), and the TrueType hinted outline entry point (`outline_glyph_tt_hinted`).

Deviations:
- `outline_glyph_hinted` is split: `outline_glyph_tt_hinted` (this file) runs the bytecode path;
  the dispatch to light autohinting, which Rust does first, lives in mod.mojo.
- Rust `HintLoader<'a>` borrows the font tables and the `HintInstance`. Here the loader owns copies
  of the byte tables it needs; the instance is passed as a `read` argument to each method.
- Rust `HintTables` cache is not ported (see instance.mojo).
- Vertical metrics: `vmtx`/`vhea` are not ported in the Mojo `FontRef` (no `Vmtx`). The Rust
  fallback path (no vertical metrics table) is always used. The bundled test fonts carry no
  `vhea`/`vmtx`, so this does not change their output; a font with `vmtx` would differ.
- Rust `Result<_, HintError>` is raised as a generic `Error` (see error.mojo); the VM still raises
  `HintError` inside `vm_run`, and `run_glyph_vm` matches it by message text.
- Rust `Point26::round` is `round_26` on both components.
- The VM's stack, CVT, storage and twilight zone are per-call copies (Rust borrows the scratch);
  only the glyph zone is copied back, because only it is read after the run.
- Rust `scratch.points` / `contour_ends` / `local_contour_ends` / `flags` / `gvar` live in the
  Mojo `GlyphScratch` (glyf.mojo); `HintScratch` (scratch.mojo) carries `out_*`, `glyph`, etc.
"""
from std.math import isfinite
from rune_font.be import *
from rune_font.metrics import *
from rune_font.outline import *
from rune_font.outline_glyph import has_non_zero_coords, outline_glyph_scaled
from rune_font.sfnt import FontRef
from rune_font.glyf import GlyphScratch, MAX_COMPOSITE_DEPTH
from rune_font.gvar import Gvar, PHANTOM_POINTS
from rune_font.hvar import Hvar
from rune_font.cff import CffScratch
from rune_font.hint.math import *
from rune_font.hint.state import *
from rune_font.hint.zone import *
from rune_font.hint.mode import *
from rune_font.hint.exec import vm_run
from rune_font.hint.instance import HintInstance
from rune_font.hint.scratch import HintScratch
from rune_font.hint.composite import *

comptime X_SHORT_VECTOR: UInt8 = 0x02
comptime Y_SHORT_VECTOR: UInt8 = 0x04
comptime REPEAT_FLAG: UInt8 = 0x08
comptime X_IS_SAME_OR_POSITIVE: UInt8 = 0x10
comptime Y_IS_SAME_OR_POSITIVE: UInt8 = 0x20
comptime ERR_BUDGET_TEXT = "TrueType bytecode exceeded instruction or loop budget"


def _f32_at(v: List[Float32], i: Int) -> Float32:
    if i < len(v):
        return v[i]
    return 0.0


def _round_f(x: Float32) -> Int32:
    return round_f32_to_i32(x)


struct HintLoader(Copyable):
    var long_loca: Bool
    var num_glyphs: UInt16
    var hmtx: Hmtx
    var v_ascender: Int32
    var v_height: Int32
    var loca: List[UInt8]
    var glyf: List[UInt8]
    var fpgm: List[UInt8]
    var prep: List[UInt8]
    var hvar: Optional[Hvar]
    var gvar: Optional[Gvar]
    var visited_components: Int
    var remaining_instructions: Int
    var phantom: List[Point26]
    var linear_advance: Float32
    var top_lsb: Int32

    def __init__(out self, font: FontRef, imm inst: HintInstance) raises:
        var head = font.head()
        var maxp = font.maxp()
        var hhea = font.hhea()
        self.hmtx = font.hmtx()
        var vm = _vertical_metrics(font, hhea)
        self.v_ascender = vm[0]
        self.v_height = vm[1]
        self.long_loca = head.is_long_loca()
        self.num_glyphs = maxp.num_glyphs
        self.loca = font.expect_table(LOCA)
        self.glyf = font.expect_table(GLYF)
        var f = font.table_data(Tag(0x6670676D))
        self.fpgm = f.take() if f else List[UInt8]()
        var p = font.table_data(Tag(0x70726570))
        self.prep = p.take() if p else List[UInt8]()
        var varied = has_non_zero_coords(inst.coords)
        self.hvar = None
        self.gvar = None
        if varied:
            self.hvar = font.hvar()
            self.gvar = font.gvar()
        self.visited_components = 0
        self.remaining_instructions = MAX_INSTRUCTIONS
        self.phantom = List[Point26](length=PHANTOM_POINTS, fill=Point26(0, 0))
        self.linear_advance = 0.0
        self.top_lsb = 0

    def glyph_slice(self, gid: UInt16) raises -> List[UInt8]:
        if gid >= self.num_glyphs:
            raise Error(ERR_GLYPH_ID)
        var err = invalid_table(LOCA)
        var idx = Int(gid)
        var start: Int
        var end: Int
        if self.long_loca:
            var a = u32_at(self.loca, idx * 4)
            var b = u32_at(self.loca, (idx + 1) * 4)
            if not a or not b:
                raise err
            start = Int(a.value())
            end = Int(b.value())
        else:
            var a = u16_at(self.loca, idx * 2)
            var b = u16_at(self.loca, (idx + 1) * 2)
            if not a or not b:
                raise err
            start = Int(a.value()) * 2
            end = Int(b.value()) * 2
        if end < start or end > len(self.glyf):
            raise err
        var out = List[UInt8]()
        for k in range(start, end):
            out.append(self.glyf[k])
        return out^

    def setup_phantom(mut self, imm inst: HintInstance, gid: UInt16, x_min: Int16, y_max: Int16, is_top: Bool) raises:
        var adv_lsb = self.hmtx.advance(gid)
        var lsb_o = self.hmtx.lsb(gid)
        if not adv_lsb or not lsb_o:
            raise Error(ERR_GLYPH_ID)
        var adv = Float32(adv_lsb.value())
        var lsb = Float32(lsb_o.value())
        var adv_eff = adv
        var lsb_eff = lsb
        if self.hvar:
            adv_eff = adv + self.hvar.value().advance_delta(gid, inst.coords)
            var d = self.hvar.value().lsb_delta(gid, inst.coords)
            lsb_eff = lsb + (d.value() if d else 0.0)
        self.linear_advance = adv_eff
        var adv_i = _round_f(adv_eff)
        var lsb_i = _round_f(lsb_eff)
        if is_top:
            self.top_lsb = lsb_i
        # No vmtx in this port (see the header): the fallback vertical metrics apply.
        var vadv = self.v_height
        var tsb = self.v_ascender - Int32(Int(y_max))
        var p0x = wsub(Int32(Int(x_min)), lsb_i)
        var p2y = wadd(Int32(Int(y_max)), tsb)
        self.phantom[0] = Point26(p0x, 0)
        self.phantom[1] = Point26(wadd(p0x, adv_i), 0)
        self.phantom[2] = Point26(0, p2y)
        self.phantom[3] = Point26(0, wsub(p2y, vadv))

    def load_glyph(
        mut self,
        imm inst: HintInstance,
        gid: UInt16,
        depth: Int,
        mut glyf: GlyphScratch,
        mut hint: HintScratch,
    ) raises:
        if depth >= MAX_COMPOSITE_DEPTH:
            raise Error("composite glyph nesting exceeds the depth limit")
        var slice = self.glyph_slice(gid)
        if len(slice) == 0:
            self.setup_phantom(inst, gid, 0, 0, depth == 0)
            self.finish_empty(inst, gid, glyf)
            return
        var err = invalid_table(GLYF)
        if len(slice) < 10:
            raise err
        var num_contours = i16_at(slice, 0)
        var x_min = i16_at(slice, 2)
        var y_max = i16_at(slice, 8)
        if not num_contours or not x_min or not y_max:
            raise err
        self.setup_phantom(inst, gid, x_min.value(), y_max.value(), depth == 0)
        if num_contours.value() == 0:
            self.finish_empty(inst, gid, glyf)
            return
        var cur = Cursor.at(slice, 10)
        if num_contours.value() > 0:
            self.load_simple(inst, gid, Int(num_contours.value()), slice, cur, glyf, hint)
        else:
            self.load_composite(inst, gid, slice, cur, depth, glyf, hint)

    def finish_empty(mut self, imm inst: HintInstance, gid: UInt16, mut glyf: GlyphScratch) raises:
        if not self.hvar and self.gvar:
            var empty_pts = List[Point]()
            var empty_ends = List[UInt16]()
            var ok = self.gvar.value().compute_deltas(gid, inst.coords, 0, empty_pts, 0, 0, empty_ends, glyf.gvar)
            if ok:
                var pp0_dx = _f32_at(glyf.gvar.total_dx, 0)
                var pp1_dx = _f32_at(glyf.gvar.total_dx, 1)
                self.phantom[0].x = wadd(self.phantom[0].x, _round_f(pp0_dx))
                self.phantom[1].x = wadd(self.phantom[1].x, _round_f(pp1_dx))
                self.linear_advance += pp1_dx - pp0_dx
        var scale = inst.scale()
        for i in range(PHANTOM_POINTS):
            var p = self.phantom[i]
            self.phantom[i] = Point26(scale_funit(p.x, scale), scale_funit(p.y, scale))

    def load_simple(
        mut self,
        imm inst: HintInstance,
        gid: UInt16,
        num_contours: Int,
        data: List[UInt8],
        mut cur: Cursor,
        mut glyf: GlyphScratch,
        mut hint: HintScratch,
    ) raises:
        var err = invalid_table(GLYF)
        var point_base = len(hint.out_scaled)
        glyf.local_contour_ends.clear()
        var prev_end = -1
        for _ in range(num_contours):
            var end = Int(cur.u16(data))
            if cur.fail:
                raise err
            if prev_end >= 0 and end <= prev_end:
                raise err
            prev_end = end
            glyf.local_contour_ends.append(UInt16(end))
        var num_points = prev_end + 1 if prev_end >= 0 else 0
        if point_base + num_points > 65535:
            raise Error(ERR_OVERFLOW)
        var instr_len = Int(cur.u16(data))
        if cur.fail:
            raise err
        var ins = read_bytes_checked(data, cur, instr_len)
        if cur.fail:
            raise err

        glyf.flags.clear()
        while len(glyf.flags) < num_points:
            var flag = cur.u8(data)
            if cur.fail:
                raise err
            glyf.flags.append(flag)
            if (flag & REPEAT_FLAG) != 0:
                var repeat = Int(cur.u8(data))
                if cur.fail:
                    raise err
                if len(glyf.flags) + repeat > num_points:
                    raise err
                for _ in range(repeat):
                    glyf.flags.append(flag)

        var total = num_points + PHANTOM_POINTS
        hint.glyph.resize_zero(total)
        var x: Int32 = 0
        for i in range(num_points):
            var flag = glyf.flags[i]
            var dx = read_coord_delta(data, cur, flag, X_SHORT_VECTOR, X_IS_SAME_OR_POSITIVE, err)
            x = wadd(x, dx)
            hint.glyph.unscaled[i] = PointI32(x, hint.glyph.unscaled[i].y)
            hint.glyph.tags[i] = flag & ON_CURVE
        var y: Int32 = 0
        for i in range(num_points):
            var flag = glyf.flags[i]
            var dy = read_coord_delta(data, cur, flag, Y_SHORT_VECTOR, Y_IS_SAME_OR_POSITIVE, err)
            y = wadd(y, dy)
            hint.glyph.unscaled[i] = PointI32(hint.glyph.unscaled[i].x, y)
        for i in range(PHANTOM_POINTS):
            hint.glyph.unscaled[num_points + i] = PointI32(self.phantom[i].x, self.phantom[i].y)

        var scale = inst.scale()
        var have_deltas = False
        if self.gvar:
            glyf.points.clear()
            for i in range(num_points):
                var u = hint.glyph.unscaled[i]
                glyf.points.append(
                    Point(Float32(u.x), Float32(u.y), (hint.glyph.tags[i] & ON_CURVE) != 0)
                )
            var orig = glyf.points.copy()
            var ends = glyf.local_contour_ends.copy()
            var ok = self.gvar.value().compute_deltas(gid, inst.coords, num_points, orig, 0, num_points, ends, glyf.gvar)
            if ok:
                have_deltas = True
                var apply_h_gvar = not self.hvar
                for i in range(total):
                    var is_h_phantom = i == num_points or i == num_points + 1
                    var u = hint.glyph.unscaled[i]
                    if is_h_phantom and not apply_h_gvar:
                        hint.glyph.cur[i] = Point26(scale_funit(u.x, scale), scale_funit(u.y, scale))
                        continue
                    var dx_f = _f32_at(glyf.gvar.total_dx, i)
                    var dy_f = _f32_at(glyf.gvar.total_dy, i)
                    var dx26 = _round_f(dx_f * 64.0)
                    var dy26 = _round_f(dy_f * 64.0)
                    var sx_in = wrap32(Int64(u.x) << 6)
                    var sy_in = wrap32(Int64(u.y) << 6)
                    var sx = mul_16dot16(wadd(sx_in, dx26), scale)
                    var sy = mul_16dot16(wadd(sy_in, dy26), scale)
                    hint.glyph.cur[i] = Point26(f26_to_i32(sx), f26_to_i32(sy))
                    hint.glyph.unscaled[i] = PointI32(
                        wadd(u.x, _round_f(dx_f)), wadd(u.y, _round_f(dy_f))
                    )
                if apply_h_gvar:
                    var pp0_dx = _f32_at(glyf.gvar.total_dx, num_points)
                    var pp1_dx = _f32_at(glyf.gvar.total_dx, num_points + 1)
                    self.linear_advance += pp1_dx - pp0_dx
        if not have_deltas:
            for i in range(total):
                var u = hint.glyph.unscaled[i]
                hint.glyph.cur[i] = Point26(scale_funit(u.x, scale), scale_funit(u.y, scale))

        for i in range(PHANTOM_POINTS):
            self.phantom[i] = hint.glyph.cur[num_points + i]
        if inst.is_enabled():
            if len(ins) > 0:
                hint.glyph.orig = hint.glyph.cur.copy()
                for i in range(PHANTOM_POINTS):
                    var p = hint.glyph.cur[num_points + i]
                    hint.glyph.cur[num_points + i] = Point26(round_26(p.x), round_26(p.y))
                hint.glyph.contours = glyf.local_contour_ends.copy()
                var update_phantom = run_glyph_vm(
                    inst, self.fpgm, self.prep, ins, False, self.remaining_instructions, hint
                )
                if update_phantom:
                    for i in range(PHANTOM_POINTS):
                        self.phantom[i] = hint.glyph.cur[num_points + i]
            elif not inst.backward_compatibility():
                for i in range(PHANTOM_POINTS):
                    var p = self.phantom[i]
                    self.phantom[i] = Point26(round_26(p.x), round_26(p.y))

        for i in range(num_points):
            hint.out_scaled.append(hint.glyph.cur[i])
            hint.out_tags.append(hint.glyph.tags[i])
        var base_u16 = UInt16(point_base)
        for k in range(len(glyf.local_contour_ends)):
            hint.out_contours.append(glyf.local_contour_ends[k] + base_u16)

    def load_composite(
        mut self,
        imm inst: HintInstance,
        gid: UInt16,
        data: List[UInt8],
        mut cur: Cursor,
        depth: Int,
        mut glyf: GlyphScratch,
        mut hint: HintScratch,
    ) raises:
        var err = invalid_table(GLYF)
        var point_base = len(hint.out_scaled)
        var contour_base = len(hint.out_contours)
        var comp_base = len(hint.components)
        var have_instructions = False
        parse_components(data, cur, hint.components, self.visited_components, have_instructions)
        var ins = read_composite_instructions(data, cur, have_instructions)

        var comp_end = len(hint.components)
        var num_comps = comp_end - comp_base
        var delta_base = len(hint.comp_dx)
        var have_deltas = False
        if self.gvar:
            var empty_pts = List[Point]()
            var empty_ends = List[UInt16]()
            var ok = self.gvar.value().compute_deltas(gid, inst.coords, num_comps, empty_pts, 0, 0, empty_ends, glyf.gvar)
            if ok:
                have_deltas = True
                for i in range(num_comps):
                    hint.comp_dx.append(_round_f(_f32_at(glyf.gvar.total_dx, i)))
                    hint.comp_dy.append(_round_f(_f32_at(glyf.gvar.total_dy, i)))
                var apply_h_gvar = not self.hvar
                for i in range(PHANTOM_POINTS):
                    if i < 2 and not apply_h_gvar:
                        continue
                    var dx = _round_f(_f32_at(glyf.gvar.total_dx, num_comps + i))
                    var dy = _round_f(_f32_at(glyf.gvar.total_dy, num_comps + i))
                    self.phantom[i] = Point26(wadd(self.phantom[i].x, dx), wadd(self.phantom[i].y, dy))
                if apply_h_gvar:
                    var pp0_dx = _f32_at(glyf.gvar.total_dx, num_comps)
                    var pp1_dx = _f32_at(glyf.gvar.total_dx, num_comps + 1)
                    self.linear_advance += pp1_dx - pp0_dx

        var scale = inst.scale()
        for i in range(PHANTOM_POINTS):
            var p = self.phantom[i]
            self.phantom[i] = Point26(scale_funit(p.x, scale), scale_funit(p.y, scale))

        var have_use_my_metrics = False
        for ci in range(num_comps):
            var comp = hint.components[comp_base + ci]
            var saved_phantom = self.phantom.copy()
            var saved_linear = self.linear_advance
            var child_base = len(hint.out_scaled)
            self.load_glyph(inst, comp.gid, depth + 1, glyf, hint)
            if comp.use_my_metrics and not have_use_my_metrics:
                have_use_my_metrics = True
            else:
                self.phantom = saved_phantom^
                self.linear_advance = saved_linear
            if comp.have_xform:
                for k in range(child_base, len(hint.out_scaled)):
                    var pt = hint.out_scaled[k]
                    var nx = wadd(mul_16dot16(pt.x, comp.xx), mul_16dot16(pt.y, comp.xy))
                    var ny = wadd(mul_16dot16(pt.x, comp.yx), mul_16dot16(pt.y, comp.yy))
                    hint.out_scaled[k] = Point26(nx, ny)
            var tx: Int32
            var ty: Int32
            if comp.is_xy:
                var dx = comp.dx
                var dy = comp.dy
                if comp.have_xform and comp.scaled_offset:
                    dx = mul_16dot16(dx, hypot_16(comp.xx, comp.xy))
                    dy = mul_16dot16(dy, hypot_16(comp.yy, comp.yx))
                if have_deltas:
                    dx = wadd(dx, hint.comp_dx[delta_base + ci])
                    dy = wadd(dy, hint.comp_dy[delta_base + ci])
                tx = scale_funit(dx, scale)
                ty = scale_funit(dy, scale)
                if comp.round and inst.is_enabled():
                    # Matches FreeType/skrifa: round only Y for hinted component offsets.
                    ty = round_26(ty)
            else:
                var p_idx = point_base + comp.parent
                var c_idx = child_base + comp.child
                if p_idx >= child_base or c_idx >= len(hint.out_scaled):
                    raise err
                var bp = hint.out_scaled[p_idx]
                var cp = hint.out_scaled[c_idx]
                tx = wsub(bp.x, cp.x)
                ty = wsub(bp.y, cp.y)
            if tx != 0 or ty != 0:
                for k in range(child_base, len(hint.out_scaled)):
                    var pt = hint.out_scaled[k]
                    hint.out_scaled[k] = Point26(wadd(pt.x, tx), wadd(pt.y, ty))
        while len(hint.components) > comp_base:
            _ = hint.components.pop()
        while len(hint.comp_dx) > delta_base:
            _ = hint.comp_dx.pop()
        while len(hint.comp_dy) > delta_base:
            _ = hint.comp_dy.pop()

        if inst.is_enabled() and len(ins) > 0:
            var count = len(hint.out_scaled) - point_base
            var total = count + PHANTOM_POINTS
            hint.glyph.resize_zero(total)
            for i in range(count):
                hint.glyph.cur[i] = hint.out_scaled[point_base + i]
            for i in range(PHANTOM_POINTS):
                hint.glyph.cur[count + i] = self.phantom[i]
            hint.glyph.orig = hint.glyph.cur.copy()
            for i in range(total):
                var p = hint.glyph.cur[i]
                hint.glyph.unscaled[i] = PointI32(p.x, p.y)
            for i in range(count):
                hint.glyph.tags[i] = hint.out_tags[point_base + i] & ~TOUCH_BOTH
            for i in range(PHANTOM_POINTS):
                var p = hint.glyph.cur[count + i]
                hint.glyph.cur[count + i] = Point26(round_26(p.x), round_26(p.y))
            hint.glyph.contours.clear()
            var base_u16 = UInt16(point_base)
            for k in range(contour_base, len(hint.out_contours)):
                hint.glyph.contours.append(hint.out_contours[k] - base_u16)
            var update_phantom = run_glyph_vm(inst, self.fpgm, self.prep, ins, True, self.remaining_instructions, hint)
            for i in range(count):
                hint.out_scaled[point_base + i] = hint.glyph.cur[i]
                hint.out_tags[point_base + i] = hint.glyph.tags[i]
            if update_phantom:
                for i in range(PHANTOM_POINTS):
                    self.phantom[i] = hint.glyph.cur[count + i]


def read_coord_delta(
    data: List[UInt8], mut cur: Cursor, flag: UInt8, short_bit: UInt8, same_or_pos_bit: UInt8, err: Error
) raises -> Int32:
    if (flag & short_bit) != 0:
        var v = Int32(Int(cur.u8(data)))
        if cur.fail:
            raise err
        return v if (flag & same_or_pos_bit) != 0 else wneg(v)
    if (flag & same_or_pos_bit) != 0:
        return 0
    var s = cur.i16(data)
    if cur.fail:
        raise err
    return Int32(Int(s))


def _vertical_metrics(font: FontRef, hhea: Hhea) raises -> Tuple[Int32, Int32]:
    # Rust `match font.os2() { Ok(os2) if typo != 0 => typo, _ => hhea }`: an OS/2 read error falls back.
    try:
        var os2 = font.os2()
        if os2.s_typo_ascender != 0 or os2.s_typo_descender != 0:
            var ta = Int32(Int(os2.s_typo_ascender))
            return (ta, ta - Int32(Int(os2.s_typo_descender)))
    except:
        pass
    var a = Int32(Int(hhea.ascender))
    return (a, a - Int32(Int(hhea.descender)))


def run_glyph_vm(
    imm inst: HintInstance,
    fpgm: List[UInt8],
    prep: List[UInt8],
    ins: List[UInt8],
    is_composite: Bool,
    mut remaining: Int,
    mut hint: HintScratch,
) raises -> Bool:
    """Runs one glyph's bytecode; returns `true` when phantom points may be updated."""
    if remaining == 0:
        return False
    var setup_cost = (len(inst.cvt) + len(inst.storage) + len(inst.twilight_cur)) // 16
    if setup_cost >= remaining:
        remaining = 0
        return False
    remaining -= setup_cost
    var stack = List[Int32](length=inst.max_stack, fill=0)
    var cvt = inst.cvt.copy()
    var storage = inst.storage.copy()
    var tw = Zone.new()
    tw.orig = inst.twilight_orig.copy()
    tw.cur = inst.twilight_cur.copy()
    tw.tags = inst.twilight_tags.copy()
    var tw_len = len(tw.cur)
    if tw_len > 65535:
        tw_len = 65535
    tw.contours = List[UInt16]()
    tw.contours.append(UInt16(tw_len))
    var fdefs = inst.fdefs.copy()
    var idefs = inst.idefs.copy()
    var vm = Vm(
        inst.retained,
        stack^,
        cvt^,
        storage^,
        tw^,
        hint.glyph.copy(),
        fdefs^,
        idefs^,
        False,
        False,
        inst.coords.copy(),
        inst.axis_count,
    )
    vm.max_instructions = remaining
    vm.graphics.pedantic = False
    var ok: Bool
    try:
        vm_run(vm, PROG_GLYPH, fpgm.copy(), prep.copy(), ins.copy(), is_composite)
        remaining = remaining - vm.executed
        if remaining < 0:
            remaining = 0
        ok = True
    except e:
        if String(e) == ERR_BUDGET_TEXT:
            remaining = 0
        else:
            remaining = remaining - vm.executed
            if remaining < 0:
                remaining = 0
        ok = False
    hint.glyph = vm.glyph.copy()
    return ok and not vm.graphics.backward_compatibility


def outline_glyph_tt_hinted[S: OutlineSink](
    font: FontRef,
    imm inst: HintInstance,
    gid: UInt16,
    mut glyf: GlyphScratch,
    mut hint: HintScratch,
    mut sink: S,
) raises -> GlyphMetrics:
    """`outline_glyph_hinted` without the autohint branch (see the header)."""
    if not inst.has_glyf or inst.effective_mode() == HM_NONE:
        var scale = inst.ppem / Float32(max(Int(inst.units_per_em), 1))
        var cff = CffScratch()
        return outline_glyph_scaled(font, gid, inst.coords, scale, glyf, cff, sink)
    hint.reset()
    var loader = HintLoader(font, inst)
    loader.load_glyph(inst, gid, 0, glyf, hint)
    var x_shift = loader.phantom[0].x
    if x_shift != 0:
        for k in range(len(hint.out_scaled)):
            var pt = hint.out_scaled[k]
            hint.out_scaled[k] = Point26(wsub(pt.x, x_shift), pt.y)
    var count = len(hint.out_scaled)
    glyf.points.clear()
    for i in range(count):
        var pt = hint.out_scaled[i]
        var tag = hint.out_tags[i]
        glyf.points.append(Point(f26_to_f32(pt.x), f26_to_f32(pt.y), (tag & ON_CURVE) != 0))
    glyf.contour_ends.clear()
    for k in range(len(hint.out_contours)):
        glyf.contour_ends.append(Int(hint.out_contours[k]))
    var bbox = compute_bbox(glyf.points)
    emit_contours(glyf.points, glyf.contour_ends, sink)
    var upem = Float32(max(Int(inst.units_per_em), 1))
    var advance_width: Float32
    if hm_preserves_linear_metrics(inst.mode()):
        advance_width = loader.linear_advance * (inst.ppem / upem)
    else:
        advance_width = f26_to_f32(wsub(loader.phantom[1].x, loader.phantom[0].x))
    var lsb: Float32
    if bbox:
        lsb = bbox.value().x_min
    else:
        lsb = f26_to_f32(scale_funit(loader.top_lsb, inst.scale()))
    return GlyphMetrics(advance_width, lsb, bbox)
