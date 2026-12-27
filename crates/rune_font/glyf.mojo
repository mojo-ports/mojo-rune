# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/glyf.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""TrueType `loca`/`glyf` outlines: simple and composite glyphs (gvar/HVAR variation in var hooks)."""
from rune_font.be import *
from rune_font.metrics import *
from rune_font.outline import *
from rune_font.sfnt import FontRef
from rune_font.hvar import Hvar
from rune_font.gvar import Gvar, GvarScratch

comptime MAX_COMPOSITE_DEPTH = 64
comptime MAX_COMPOSITE_COMPONENTS = 4096
comptime MAX_GLYF_POINTS = 65536
comptime MAX_GLYF_CONTOURS = 65536

comptime ON_CURVE_POINT: UInt8 = 0x01
comptime X_SHORT_VECTOR: UInt8 = 0x02
comptime Y_SHORT_VECTOR: UInt8 = 0x04
comptime REPEAT_FLAG: UInt8 = 0x08
comptime X_IS_SAME_OR_POSITIVE: UInt8 = 0x10
comptime Y_IS_SAME_OR_POSITIVE: UInt8 = 0x20

comptime ARG_1_AND_2_ARE_WORDS: UInt16 = 0x0001
comptime ARGS_ARE_XY_VALUES: UInt16 = 0x0002
comptime ROUND_XY_TO_GRID: UInt16 = 0x0004
comptime WE_HAVE_A_SCALE: UInt16 = 0x0008
comptime MORE_COMPONENTS: UInt16 = 0x0020
comptime WE_HAVE_AN_X_AND_Y_SCALE: UInt16 = 0x0040
comptime WE_HAVE_A_TWO_BY_TWO: UInt16 = 0x0080
comptime USE_MY_METRICS: UInt16 = 0x0200
comptime SCALED_COMPONENT_OFFSET: UInt16 = 0x0800
comptime UNSCALED_COMPONENT_OFFSET: UInt16 = 0x1000


@fieldwise_init
struct Component(Copyable, ImplicitlyCopyable):
    var gid: UInt16
    var matched: Bool  # False: Xy offset, True: matched points
    var dx: Float32
    var dy: Float32
    var round: Bool
    var parent: UInt16
    var child: UInt16
    var xx: Float32
    var yx: Float32
    var xy: Float32
    var yy: Float32
    var have_xform: Bool
    var use_my_metrics: Bool


@fieldwise_init
struct LoadedGlyph(Copyable, ImplicitlyCopyable):
    var advance: Float32
    var lsb: Float32
    var pp0_x: Float32


struct GlyphScratch(Copyable):
    var points: List[Point]
    var contour_ends: List[Int]
    var local_contour_ends: List[UInt16]
    var flags: List[UInt8]
    var components: List[Component]
    var gvar: GvarScratch

    def __init__(out self):
        self.gvar = GvarScratch()
        self.points = List[Point]()
        self.contour_ends = List[Int]()
        self.local_contour_ends = List[UInt16]()
        self.flags = List[UInt8]()
        self.components = List[Component]()

    def reset(mut self):
        self.points.clear()
        self.contour_ends.clear()
        self.local_contour_ends.clear()
        self.flags.clear()
        self.components.clear()


struct OutlineCtx(Copyable):
    var head: Head
    var maxp: Maxp
    var hmtx: Hmtx
    var loca: List[UInt8]
    var glyf: List[UInt8]
    var hvar: Optional[Hvar]
    var gvar: Optional[Gvar]
    var coords: List[Int16]
    var varied: Bool
    var visited_components: Int

    def __init__(out self, font: FontRef, coords: List[Int16]) raises:
        self.head = font.head()
        self.maxp = font.maxp()
        var hhea = font.hhea()
        self.hmtx = Hmtx(font.expect_table(HMTX), hhea.number_of_h_metrics, self.maxp.num_glyphs)
        self.loca = font.expect_table(LOCA)
        self.glyf = font.expect_table(GLYF)
        var varied = False
        for i in range(len(coords)):
            if coords[i] != 0:
                varied = True
        self.varied = varied
        self.hvar = None
        self.gvar = None
        if varied:
            self.hvar = font.hvar()
            var gt = font.table_data(GVAR)
            if gt:
                self.gvar = Optional[Gvar](Gvar(gt.take()))
        self.coords = coords.copy()
        self.visited_components = 0

    def glyph_range(self, gid: UInt16) raises -> Tuple[Int, Int]:
        """(start, end) byte range of the glyph inside `glyf` (empty when start == end)."""
        if gid >= self.maxp.num_glyphs:
            raise Error(ERR_GLYPH_ID)
        var idx = Int(gid)
        var start: Int
        var end: Int
        if self.head.is_long_loca():
            var a = u32_at(self.loca, idx * 4)
            var b = u32_at(self.loca, (idx + 1) * 4)
            if not a or not b:
                raise invalid_table(LOCA)
            start = Int(a.value())
            end = Int(b.value())
        else:
            var a = u16_at(self.loca, idx * 2)
            var b = u16_at(self.loca, (idx + 1) * 2)
            if not a or not b:
                raise invalid_table(LOCA)
            start = Int(a.value()) * 2
            end = Int(b.value()) * 2
        if end < start or end > len(self.glyf):
            raise invalid_table(LOCA)
        return (start, end)

    def resolve_metrics(
        self, gid: UInt16, pp0_dx: Float32, pp1_dx: Float32, shifted_x_min: Optional[Float32], orig_x_min: Int16
    ) raises -> LoadedGlyph:
        var m_adv = self.hmtx.advance(gid)
        var m_lsb = self.hmtx.lsb(gid)
        if not m_adv or not m_lsb:
            raise Error(ERR_GLYPH_ID)
        var base_adv = Float32(m_adv.value())
        var base_lsb = Float32(m_lsb.value())
        var advance: Float32
        if self.hvar:
            advance = base_adv + self.hvar.value().advance_delta(gid, self.coords)
        else:
            advance = base_adv + (pp1_dx - pp0_dx)
        var lsb: Float32
        var hdelta = Optional[Float32]()
        if self.hvar:
            hdelta = self.hvar.value().lsb_delta(gid, self.coords)
        if hdelta:
            lsb = base_lsb + hdelta.value()
        elif self.varied and self.gvar:
            if shifted_x_min:
                lsb = shifted_x_min.value() - (Float32(orig_x_min) - base_lsb)
            else:
                lsb = base_lsb - pp0_dx
        else:
            lsb = base_lsb
        var pp0_x = Float32(Int32(orig_x_min) - Int32(m_lsb.value())) + pp0_dx
        return LoadedGlyph(advance, lsb, pp0_x)

    def load_empty(mut self, gid: UInt16, orig_x_min: Int16, mut scratch: GlyphScratch) raises -> LoadedGlyph:
        var pp0_dx: Float32 = 0.0
        var pp1_dx: Float32 = 0.0
        if self.gvar:
            var none_pts = List[Point]()
            var none_ends = List[UInt16]()
            if self.gvar.value().compute_deltas(gid, self.coords, 0, none_pts, 0, 0, none_ends, scratch.gvar):
                pp0_dx = scratch.gvar.total_dx[0]
                pp1_dx = scratch.gvar.total_dx[1]
        return self.resolve_metrics(gid, pp0_dx, pp1_dx, None, orig_x_min)

    def load_glyph(mut self, gid: UInt16, depth: Int, mut scratch: GlyphScratch) raises -> LoadedGlyph:
        if depth >= MAX_COMPOSITE_DEPTH:
            raise Error(ERR_COMPOSITE)
        var rng = self.glyph_range(gid)
        var start = rng[0]
        var end = rng[1]
        if start == end:
            return self.load_empty(gid, 0, scratch)
        if end - start < 10:
            raise invalid_table(GLYF)
        var num_contours = i16_at(self.glyf, start).value()
        var orig_x_min = i16_at(self.glyf, start + 2).value()
        if num_contours == 0:
            return self.load_empty(gid, orig_x_min, scratch)
        if num_contours > 0:
            return self.load_simple(gid, Int(num_contours), orig_x_min, start, end, scratch)
        return self.load_composite(gid, orig_x_min, start, end, depth, scratch)

    def load_simple(
        mut self,
        gid: UInt16,
        num_contours: Int,
        orig_x_min: Int16,
        start: Int,
        end: Int,
        mut scratch: GlyphScratch,
    ) raises -> LoadedGlyph:
        # The glyph window is glyf[start..end); a local view bounds every read.
        var s = slice_owned(self.glyf, start, end - start)
        var cur = Cursor.at(s, 10)
        var point_base = len(scratch.points)
        if num_contours > MAX_GLYF_CONTOURS - len(scratch.contour_ends):
            raise Error(ERR_OVERFLOW)
        scratch.local_contour_ends.clear()
        var prev_end = -1
        for _ in range(num_contours):
            var e = Int(cur.u16(s))
            if cur.fail:
                raise invalid_table(GLYF)
            if prev_end >= 0 and e <= prev_end:
                raise invalid_table(GLYF)
            prev_end = e
            scratch.local_contour_ends.append(UInt16(e))
            scratch.contour_ends.append(point_base + e)
        var num_points = prev_end + 1 if prev_end >= 0 else 0
        if num_points > MAX_GLYF_POINTS - point_base:
            raise Error(ERR_OVERFLOW)
        var instr_len = Int(cur.u16(s))
        cur.skip(s, instr_len)
        if cur.fail:
            raise invalid_table(GLYF)
        scratch.flags.clear()
        while len(scratch.flags) < num_points:
            var flag = cur.u8(s)
            if cur.fail:
                raise invalid_table(GLYF)
            scratch.flags.append(flag)
            if (flag & REPEAT_FLAG) != 0:
                var repeat = Int(cur.u8(s))
                if cur.fail:
                    raise invalid_table(GLYF)
                if len(scratch.flags) + repeat > num_points:
                    raise invalid_table(GLYF)
                for _ in range(repeat):
                    scratch.flags.append(flag)
        var x: Int32 = 0
        for i in range(num_points):
            var flag = scratch.flags[i]
            var dx: Int32
            if (flag & X_SHORT_VECTOR) != 0:
                var v = Int32(cur.u8(s))
                dx = v if (flag & X_IS_SAME_OR_POSITIVE) != 0 else -v
            elif (flag & X_IS_SAME_OR_POSITIVE) != 0:
                dx = 0
            else:
                dx = Int32(cur.i16(s))
            if cur.fail:
                raise invalid_table(GLYF)
            x = x + dx
            scratch.points.append(Point(Float32(x), 0.0, (flag & ON_CURVE_POINT) != 0))
        var y: Int32 = 0
        for i in range(num_points):
            var flag = scratch.flags[i]
            var dy: Int32
            if (flag & Y_SHORT_VECTOR) != 0:
                var v = Int32(cur.u8(s))
                dy = v if (flag & Y_IS_SAME_OR_POSITIVE) != 0 else -v
            elif (flag & Y_IS_SAME_OR_POSITIVE) != 0:
                dy = 0
            else:
                dy = Int32(cur.i16(s))
            if cur.fail:
                raise invalid_table(GLYF)
            y = y + dy
            scratch.points[point_base + i].y = Float32(y)
        var pp0_dx: Float32 = 0.0
        var pp1_dx: Float32 = 0.0
        if self.gvar:
            if self.gvar.value().compute_deltas(
                gid,
                self.coords,
                num_points,
                scratch.points,
                point_base,
                num_points,
                scratch.local_contour_ends,
                scratch.gvar,
            ):
                pp0_dx = scratch.gvar.total_dx[num_points]
                pp1_dx = scratch.gvar.total_dx[num_points + 1]
                for i in range(num_points):
                    scratch.points[point_base + i].x += scratch.gvar.total_dx[i]
                    scratch.points[point_base + i].y += scratch.gvar.total_dy[i]
        var shifted_min = points_x_min(scratch.points, point_base, point_base + num_points)
        if shifted_min:
            shifted_min = Optional[Float32](shifted_min.value() - pp0_dx)
        return self.resolve_metrics(gid, pp0_dx, pp1_dx, shifted_min, orig_x_min)

    def load_composite(
        mut self,
        gid: UInt16,
        orig_x_min: Int16,
        start: Int,
        end: Int,
        depth: Int,
        mut scratch: GlyphScratch,
    ) raises -> LoadedGlyph:
        var s = slice_owned(self.glyf, start, end - start)
        var cur = Cursor.at(s, 10)
        var point_base = len(scratch.points)
        var comp_base = len(scratch.components)
        while True:
            self.visited_components += 1
            if self.visited_components > MAX_COMPOSITE_COMPONENTS:
                raise Error(ERR_COMPOSITE)
            var flags = cur.u16(s)
            var comp_gid = cur.u16(s)
            if cur.fail:
                raise invalid_table(GLYF)
            var round = (flags & ROUND_XY_TO_GRID) != 0
            var matched = False
            var dx: Float32 = 0.0
            var dy: Float32 = 0.0
            var parent: UInt16 = 0
            var child: UInt16 = 0
            var words = (flags & ARG_1_AND_2_ARE_WORDS) != 0
            var xy_vals = (flags & ARGS_ARE_XY_VALUES) != 0
            if words and xy_vals:
                dx = Float32(cur.i16(s))
                dy = Float32(cur.i16(s))
            elif (not words) and xy_vals:
                dx = Float32(cur.i8(s))
                dy = Float32(cur.i8(s))
            elif words:
                matched = True
                parent = cur.u16(s)
                child = cur.u16(s)
            else:
                matched = True
                parent = UInt16(cur.u8(s))
                child = UInt16(cur.u8(s))
            if cur.fail:
                raise invalid_table(GLYF)
            var xx: Float32 = 1.0
            var yx: Float32 = 0.0
            var xy: Float32 = 0.0
            var yy: Float32 = 1.0
            var have_xform = False
            if (flags & WE_HAVE_A_SCALE) != 0:
                var sc = f2dot14_to_f32(cur.i16(s))
                xx = sc
                yy = sc
                have_xform = True
            elif (flags & WE_HAVE_AN_X_AND_Y_SCALE) != 0:
                xx = f2dot14_to_f32(cur.i16(s))
                yy = f2dot14_to_f32(cur.i16(s))
                have_xform = True
            elif (flags & WE_HAVE_A_TWO_BY_TWO) != 0:
                xx = f2dot14_to_f32(cur.i16(s))
                yx = f2dot14_to_f32(cur.i16(s))
                xy = f2dot14_to_f32(cur.i16(s))
                yy = f2dot14_to_f32(cur.i16(s))
                have_xform = True
            if cur.fail:
                raise invalid_table(GLYF)
            if (
                have_xform
                and (flags & (SCALED_COMPONENT_OFFSET | UNSCALED_COMPONENT_OFFSET)) == SCALED_COMPONENT_OFFSET
                and not matched
            ):
                dx *= hypot_f32(xx, xy)
                dy *= hypot_f32(yx, yy)
            scratch.components.append(
                Component(
                    comp_gid, matched, dx, dy, round, parent, child, xx, yx, xy, yy, have_xform,
                    (flags & USE_MY_METRICS) != 0,
                )
            )
            if (flags & MORE_COMPONENTS) == 0:
                break
        var comp_end = len(scratch.components)
        var num_comps = comp_end - comp_base
        var pp0_dx: Float32 = 0.0
        var pp1_dx: Float32 = 0.0
        if self.gvar:
            var none_pts = List[Point]()
            var none_ends = List[UInt16]()
            if self.gvar.value().compute_deltas(
                gid, self.coords, num_comps, none_pts, 0, 0, none_ends, scratch.gvar
            ):
                pp0_dx = scratch.gvar.total_dx[num_comps]
                pp1_dx = scratch.gvar.total_dx[num_comps + 1]
                for i in range(num_comps):
                    if not scratch.components[comp_base + i].matched:
                        scratch.components[comp_base + i].dx += scratch.gvar.total_dx[i]
                        scratch.components[comp_base + i].dy += scratch.gvar.total_dy[i]
        var selected = Optional[LoadedGlyph]()
        for ci in range(comp_base, comp_end):
            var comp = scratch.components[ci]
            var child_base = len(scratch.points)
            var loaded = self.load_glyph(comp.gid, depth + 1, scratch)
            if comp.use_my_metrics:
                selected = Optional[LoadedGlyph](loaded)
            if comp.have_xform:
                for k in range(child_base, len(scratch.points)):
                    var px = scratch.points[k].x
                    var py = scratch.points[k].y
                    scratch.points[k].x = comp.xx * px + comp.xy * py
                    scratch.points[k].y = comp.yx * px + comp.yy * py
            var tx: Float32
            var ty: Float32
            if not comp.matched:
                if comp.round:
                    tx = round_f32(comp.dx)
                    ty = round_f32(comp.dy)
                else:
                    tx = comp.dx
                    ty = comp.dy
            else:
                var p_idx = point_base + Int(comp.parent)
                var c_idx = child_base + Int(comp.child)
                if p_idx >= child_base or c_idx >= len(scratch.points):
                    raise invalid_table(GLYF)
                tx = scratch.points[p_idx].x - scratch.points[c_idx].x
                ty = scratch.points[p_idx].y - scratch.points[c_idx].y
            if tx != 0.0 or ty != 0.0:
                for k in range(child_base, len(scratch.points)):
                    scratch.points[k].x += tx
                    scratch.points[k].y += ty
        scratch.components.shrink(comp_base)
        if selected:
            return selected.value()
        var shifted_min = points_x_min(scratch.points, point_base, len(scratch.points))
        if shifted_min:
            shifted_min = Optional[Float32](shifted_min.value() - pp0_dx)
        return self.resolve_metrics(gid, pp0_dx, pp1_dx, shifted_min, orig_x_min)


def outline_glyf_glyph[S: OutlineSink](
    font: FontRef, gid: UInt16, coords: List[Int16], mut scratch: GlyphScratch, mut sink: S
) raises -> GlyphMetrics:
    scratch.reset()
    var ctx = OutlineCtx(font, coords)
    var loaded = ctx.load_glyph(gid, 0, scratch)
    if loaded.pp0_x != 0.0:
        for i in range(len(scratch.points)):
            scratch.points[i].x -= loaded.pp0_x
    var bbox = compute_bbox(scratch.points)
    emit_contours(scratch.points, scratch.contour_ends, sink)
    return GlyphMetrics(loaded.advance, loaded.lsb, bbox)
