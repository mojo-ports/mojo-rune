# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/tests/autohint_and_audit.rs (autohint_snaps_baseline_cap_stems_and_preserves_x, autohint_fallback_dispatches_and_hints_bundled_inter)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Deviations: Rust `autohint_points` contour pairs are split into `start`/`end` lists. Rust `Cmd` values are
# flattened into `Rec` (codes: 0 M, 1 L, 2 Q, 3 C, 4 Z). Rust `run_glyph_code` (tt_hinting.rs) is not used here. Rust `run_glyph_code` takes `&mut` slices and returns the stack; here the cvt, storage and
# glyph buffers are moved in and returned in `RunOut`. Rust `Result<_, HintError>` assertions compare the
# error text (`String(HintError)`), since Mojo HintError is a (kind, val, text) value. `Vm::stack_values()`
# is `stack[:sp]`. The `InterVariable.ttf` case is skipped: the font is not present in this checkout.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_font.glyf import GlyphScratch
from rune_font.outline import OutlineSink, GlyphMetrics
from rune_font.cff import CffScratch
from rune_font.outline_glyph import outline_glyph_scaled
from rune_font.hint.error import HintError, HE_INSTRUCTION_BUDGET, HE_INVALID_CVT_INDEX, HE_INVALID_STORAGE_INDEX, HE_INVALID_POINT_INDEX, HE_DEFINITION_IN_GLYPH, HE_CALL_STACK_OVERFLOW, HE_DIVIDE_BY_ZERO, HE_INVALID_PPEM
from rune_font.hint.zone import Zone, FuncDef, func_def_empty, ON_CURVE, TOUCH_Y, PROG_FONT, PROG_PREP, PROG_GLYPH
from rune_font.hint.math import Point26, PointI32, RoundState, ROUND_GRID, ROUND_HALF_GRID, ROUND_DOUBLE_GRID, ROUND_DOWN_TO_GRID, ROUND_UP_TO_GRID, ROUND_OFF, ROUND_SUPER, ROUND_SUPER45, mul_div, mul_div_no_round, mul_26dot6, div_26dot6, mul14, dot14, normalize14, compute_hinted_scale
from rune_font.hint.state import Vm, retained_new
from rune_font.hint.exec import vm_run
from rune_font.hint.misc import GETINFO_SEL_VERSION, GETINFO_SEL_CLEARTYPE, GETINFO_SEL_SUBPIXEL_POS, GETINFO_SEL_SYMMETRIC, GETINFO_SEL_GRAYSCALE_CLEARTYPE, GETINFO_VERSION, GETINFO_RES_CLEARTYPE, GETINFO_RES_SUBPIXEL_POS, GETINFO_RES_SYMMETRIC, GETINFO_RES_GRAYSCALE_CLEARTYPE
from rune_font.hint.mode import HM_NONE, HM_VERTICAL, HM_MONO, HM_SMOOTH_LCD, HM_AUTO_LIGHT
from rune_font.hint.gasp import Gasp, gasp_behavior, GASP_GRIDFIT, GASP_DOGRAY, GASP_SYMMETRIC_GRIDFIT, GASP_SYMMETRIC_SMOOTHING
from rune_font.hint.mod import has_hinting, HintProgram, new_hint_instance, outline_glyph_hinted
from rune_font.hint.scratch import HintScratch
from rune_font.hint.instance import HintInstance
from rune_font.hint.mod import instance_from_program
from rune_font.hint.autohint import autohint_points
from rune_font.hint.blues import autohint_metrics_from_units_per_em, autohint_metrics_from_font, autohint_snap_blue, AutoHintMetrics
from rune_font.hint.record import XY
from rune_font.hint.mode import HM_AUTO_LIGHT, HM_AUTO_FALLBACK, HM_VERTICAL
from rune_font.outline_glyph import outline_glyph_scaled
from rune_font.cff import CffScratch
from std.math import nan, inf


# ---------- byte helpers (Rust common/mod.rs) ----------

def pu16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pi16(mut o: List[UInt8], v: Int):
    pu16(o, v & 0xFFFF)


def pu16u(mut o: List[UInt8], v: UInt16):
    pu16(o, Int(v))


def pu32(mut o: List[UInt8], v: Int):
    pu16(o, (v >> 16) & 0xFFFF)
    pu16(o, v & 0xFFFF)


def pi32(mut o: List[UInt8], v: Int):
    pu32(o, v & 0xFFFFFFFF)


def app(mut o: List[UInt8], x: List[UInt8]):
    for b in x:
        o.append(b)


def B(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v & 0xFF))
    return out^


def T(s: StringLiteral) -> Tag:
    return Tag.new(s)


def build_sfnt(var tags: List[Tag], var blobs: List[List[UInt8]]) -> List[UInt8]:
    # The table directory must be sorted by tag (binary search in the reader).
    for i in range(1, len(tags)):
        var j = i
        while j > 0 and tags[j].to_u32() < tags[j - 1].to_u32():
            var tt = tags[j]
            tags[j] = tags[j - 1]
            tags[j - 1] = tt
            var bb = blobs[j].copy()
            blobs[j] = blobs[j - 1].copy()
            blobs[j - 1] = bb^
            j -= 1
    var out = List[UInt8]()
    pu32(out, 0x00010000)
    pu16(out, len(tags))
    for _ in range(3):
        pu16(out, 0)
    var off = 12 + len(tags) * 16
    for i in range(len(tags)):
        pu32(out, Int(tags[i].to_u32()))
        pu32(out, 0)
        pu32(out, off)
        pu32(out, len(blobs[i]))
        off += (len(blobs[i]) + 3) & ~3
    for i in range(len(tags)):
        app(out, blobs[i])
        while len(out) % 4 != 0:
            out.append(0)
    return out^


struct Tables(Copyable):
    var tags: List[Tag]
    var blobs: List[List[UInt8]]

    def __init__(out self):
        self.tags = List[Tag]()
        self.blobs = List[List[UInt8]]()

    def push(mut self, tag: Tag, var blob: List[UInt8]):
        self.tags.append(tag)
        self.blobs.append(blob^)

    def remove(mut self, tag: Tag):
        """Rust `tables.retain(|(t, _)| *t != tag)`."""
        var nt = List[Tag]()
        var nb = List[List[UInt8]]()
        for i in range(len(self.tags)):
            if self.tags[i].to_u32() != tag.to_u32():
                nt.append(self.tags[i])
                nb.append(self.blobs[i].copy())
        self.tags = nt^
        self.blobs = nb^

    def build(self) -> List[UInt8]:
        return build_sfnt(self.tags.copy(), self.blobs.copy())


def set16(mut blob: List[UInt8], off: Int, v: Int):
    blob[off] = UInt8((v >> 8) & 0xFF)
    blob[off + 1] = UInt8(v & 0xFF)


def base_tables(num_glyphs: Int, cps: List[Int], gids: List[Int], advances: List[Int]) -> Tables:
    var head = List[UInt8](length=54, fill=0)
    set16(head, 18, 1000)
    var hhea = List[UInt8](length=36, fill=0)
    set16(hhea, 34, num_glyphs)
    var maxp = List[UInt8]()
    pu32(maxp, 0x00005000)
    pu16(maxp, num_glyphs)
    var hmtx = List[UInt8]()
    for i in range(num_glyphs):
        pu16(hmtx, advances[i] if i < len(advances) else 500)
        pi16(hmtx, 10)
    var order = List[Int]()
    for i in range(len(cps)):
        order.append(i)
    for i in range(1, len(order)):
        var j = i
        while j > 0 and cps[order[j]] < cps[order[j - 1]]:
            var tmp = order[j]
            order[j] = order[j - 1]
            order[j - 1] = tmp
            j -= 1
    var sub = List[UInt8]()
    pu16(sub, 12)
    pu16(sub, 0)
    pu32(sub, 16 + len(order) * 12)
    pu32(sub, 0)
    pu32(sub, len(order))
    for k in order:
        pu32(sub, cps[k])
        pu32(sub, cps[k])
        pu32(sub, gids[k])
    var cmap = List[UInt8]()
    pu16(cmap, 0)
    pu16(cmap, 1)
    pu16(cmap, 3)
    pu16(cmap, 10)
    pu32(cmap, 12)
    app(cmap, sub)
    var t = Tables()
    t.push(T("head"), head^)
    t.push(T("hhea"), hhea^)
    t.push(T("maxp"), maxp^)
    t.push(T("hmtx"), hmtx^)
    t.push(T("cmap"), cmap^)
    return t^


def build_ivs(d0: List[Int], d1: List[Int]) -> List[UInt8]:
    """Rust `build_ivs`: 1-axis ItemVariationStore, two regions (d1 holds pairs)."""
    var rl = List[UInt8]()
    pu16(rl, 1)
    pu16(rl, 2)
    for v in [0, 16384, 16384, 8192, 16384, 16384]:
        pi16(rl, v)
    var sub0 = List[UInt8]()
    for v in [len(d0), 1, 1, 0]:
        pu16(sub0, v)
    for v in d0:
        pi16(sub0, v)
    var sub1 = List[UInt8]()
    for v in [len(d1) // 2, 2, 2, 0, 1]:
        pu16(sub1, v)
    for v in d1:
        pi16(sub1, v)
    var out = List[UInt8]()
    pu16(out, 1)
    pu32(out, 16)
    pu16(out, 2)
    var s0_off = 16 + len(rl)
    pu32(out, s0_off)
    pu32(out, s0_off + len(sub0))
    app(out, rl)
    app(out, sub0)
    app(out, sub1)
    return out^


# ---------- VM helpers ----------

struct RunOut(Copyable):
    var stack: List[Int32]
    var bc: Bool
    var cvt: List[Int32]
    var storage: List[Int32]
    var glyph: Zone

    def __init__(out self, var stack: List[Int32], bc: Bool, var cvt: List[Int32], var storage: List[Int32], var glyph: Zone):
        self.stack = stack^
        self.bc = bc
        self.cvt = cvt^
        self.storage = storage^
        self.glyph = glyph^


def run_glyph_code(
    mode: Int,
    ppem: Int,
    var fpgm: List[UInt8],
    var prep: List[UInt8],
    var code: List[UInt8],
    var cvt: List[Int32],
    var storage: List[Int32],
    var glyph: Zone,
) raises -> RunOut:
    var stack = List[Int32](length=64, fill=0)
    var fdefs = List[FuncDef](length=16, fill=func_def_empty())
    var idefs = List[FuncDef](length=8, fill=func_def_empty())
    var vm = Vm(
        retained_new(mode, 1 << 16, Int32(ppem)),
        stack^,
        cvt^,
        storage^,
        Zone.new(),
        glyph^,
        fdefs^,
        idefs^,
        True,
        True,
        List[Int16](),
        0,
    )
    if len(fpgm) > 0:
        vm_run(vm, PROG_FONT, fpgm.copy(), prep.copy(), code.copy(), False)
    if len(prep) > 0:
        vm_run(vm, PROG_PREP, fpgm.copy(), prep.copy(), code.copy(), False)
    vm_run(vm, PROG_GLYPH, fpgm.copy(), prep.copy(), code.copy(), False)
    var st = List[Int32]()
    for i in range(vm.sp):
        st.append(vm.stack[i])
    return RunOut(st^, vm.graphics.backward_compatibility, vm.cvt.copy(), vm.storage.copy(), vm.glyph.copy())


def make_zone(pts: List[Tuple[Int, Int]]) -> Zone:
    var z = Zone.new()
    for p in pts:
        var pt = Point26(Int32(p[0]), Int32(p[1]))
        z.orig.append(pt)
        z.cur.append(pt)
        z.unscaled.append(PointI32(Int32(p[0]), Int32(p[1])))
        z.tags.append(ON_CURVE)
    if len(pts) > 0:
        z.contours.append(UInt16(len(pts) - 1))
    return z^


def coords1(v: Int) -> List[Int16]:
    var l = List[Int16]()
    l.append(Int16(v))
    return l^


def err_text(kind: Int, val: Int = 0) -> String:
    return String(HintError(kind, val))


def expect_run_err(
    mode: Int,
    ppem: Int,
    var fpgm: List[UInt8],
    var code: List[UInt8],
    var cvt: List[Int32],
    var storage: List[Int32],
    var glyph: Zone,
) raises -> String:
    var msg = String("ok")
    try:
        _ = run_glyph_code(mode, ppem, fpgm^, List[UInt8](), code^, cvt^, storage^, glyph^)
    except e:
        msg = String(e)
    return msg


# ---------- sink ----------

struct Rec(OutlineSink, Copyable):
    var codes: List[Int]
    var vals: List[Float32]

    def __init__(out self):
        self.codes = List[Int]()
        self.vals = List[Float32]()

    def move_to(mut self, x: Float32, y: Float32):
        self.codes.append(0)
        self.vals.append(x)
        self.vals.append(y)

    def line_to(mut self, x: Float32, y: Float32):
        self.codes.append(1)
        self.vals.append(x)
        self.vals.append(y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.codes.append(2)
        self.vals.append(cx)
        self.vals.append(cy)
        self.vals.append(x)
        self.vals.append(y)

    def curve_to(mut self, a: Float32, b: Float32, c: Float32, d: Float32, x: Float32, y: Float32):
        self.codes.append(3)
        self.vals.append(a)
        self.vals.append(b)
        self.vals.append(c)
        self.vals.append(d)
        self.vals.append(x)
        self.vals.append(y)

    def close(mut self):
        self.codes.append(4)


def same_cmds(a: Rec, b: Rec) -> Bool:
    if len(a.codes) != len(b.codes) or len(a.vals) != len(b.vals):
        return False
    for i in range(len(a.codes)):
        if a.codes[i] != b.codes[i]:
            return False
    for i in range(len(a.vals)):
        if a.vals[i].to_bits() != b.vals[i].to_bits():
            return False
    return True


def load_file(path: String) raises -> List[UInt8]:
    var data: List[UInt8]
    with open(path, "r") as f:
        data = f.read_bytes()
    return data^



def build_sfnt_ver(version: UInt32, var tags: List[Tag], var blobs: List[List[UInt8]]) -> List[UInt8]:
    var sorted = build_sfnt(tags.copy(), blobs.copy())
    # Only the first four bytes differ from `build_sfnt`; rewrite the sfnt version tag.
    sorted[0] = UInt8((version >> 24) & 0xFF)
    sorted[1] = UInt8((version >> 16) & 0xFF)
    sorted[2] = UInt8((version >> 8) & 0xFF)
    sorted[3] = UInt8(version & 0xFF)
    return sorted^


def build_simple_glyf(contours: List[List[Tuple[Int, Int]]]) -> List[UInt8]:
    var x0 = 32767
    var y0 = 32767
    var x1 = -32768
    var y1 = -32768
    for c in contours:
        for p in c:
            x0 = min(x0, p[0])
            y0 = min(y0, p[1])
            x1 = max(x1, p[0])
            y1 = max(y1, p[1])
    var g = List[UInt8]()
    pi16(g, len(contours))
    pi16(g, x0)
    pi16(g, y0)
    pi16(g, x1)
    pi16(g, y1)
    var total = 0
    for c in contours:
        total += len(c)
        pu16(g, total - 1)
    pu16(g, 0)
    for _ in range(total):
        g.append(0x01)
    var px = 0
    var py = 0
    for c in contours:
        for p in c:
            pi16(g, p[0] - px)
            px = p[0]
    for c in contours:
        for p in c:
            pi16(g, p[1] - py)
            py = p[1]
    while len(g) % 4 != 0:
        g.append(0)
    return g^


def build_ttf(glyphs: List[List[UInt8]], cmap: List[Tuple[Int, Int]], prog: List[UInt8], has_prog: Bool, os2: Bool) raises -> List[UInt8]:
    var adv = List[Int]()
    for _ in range(len(glyphs)):
        adv.append(700)
    var cps = List[Int]()
    var gids = List[Int]()
    for c in cmap:
        cps.append(c[0])
        gids.append(c[1])
    var tables = base_tables(len(glyphs), cps, gids, adv)
    set16(tables.blobs[0], 50, 1)
    tables.remove(T("maxp"))
    var maxp = List[UInt8]()
    pu32(maxp, 0x00010000)
    for v in [len(glyphs), 64, 4, 0, 0, 2, 0, 0, 0, 0, 32, 0, 0, 0]:
        pu16(maxp, v)
    tables.push(T("maxp"), maxp^)
    var loca = List[UInt8]()
    var glyf = List[UInt8]()
    for gl in glyphs:
        pu32(loca, len(glyf))
        app(glyf, gl)
    pu32(loca, len(glyf))
    tables.push(T("loca"), loca^)
    tables.push(T("glyf"), glyf^)
    if os2:
        var o = List[UInt8](length=96, fill=0)
        var vals: List[Tuple[Int, Int]] = [(0, 4), (68, 800), (70, -200), (86, 500), (88, 700)]
        for v in vals:
            set16(o, v[0], v[1])
        tables.push(T("OS/2"), o^)
    if has_prog:
        tables.push(T("fpgm"), prog.copy())
        tables.push(T("prep"), prog.copy())
    return build_sfnt(tables.tags.copy(), tables.blobs.copy())


def collect_xy(sink: Rec) -> Tuple[List[Float32], List[Float32]]:
    var xs = List[Float32]()
    var ys = List[Float32]()
    var vi = 0
    for c in sink.codes:
        if c == 0 or c == 1:
            xs.append(sink.vals[vi])
            ys.append(sink.vals[vi + 1])
            vi += 2
        elif c == 2:
            xs.append(sink.vals[vi])
            ys.append(sink.vals[vi + 1])
            xs.append(sink.vals[vi + 2])
            ys.append(sink.vals[vi + 3])
            vi += 4
        elif c == 3:
            xs.append(sink.vals[vi])
            ys.append(sink.vals[vi + 1])
            xs.append(sink.vals[vi + 2])
            ys.append(sink.vals[vi + 3])
            xs.append(sink.vals[vi + 4])
            ys.append(sink.vals[vi + 5])
            vi += 6
    return (xs^, ys^)


def unique_y(sink: Rec) -> List[Float32]:
    var ys = collect_xy(sink)[1].copy()
    for i in range(1, len(ys)):
        var j = i
        while j > 0 and ys[j] < ys[j - 1]:
            var t = ys[j]
            ys[j] = ys[j - 1]
            ys[j - 1] = t
            j -= 1
    var out = List[Float32]()
    for y in ys:
        if len(out) == 0 or abs(y - out[len(out) - 1]) >= 1e-4:
            out.append(y)
    return out^


def assert_same_x(a: Rec, b: Rec) raises:
    var xa = collect_xy(a)[0].copy()
    var xb = collect_xy(b)[0].copy()
    assert_equal(len(xa), len(xb))
    for i in range(len(xa)):
        assert_equal(xa[i].to_bits(), xb[i].to_bits())


def h_glyph(lo: Int, hi: Int) -> List[UInt8]:
    var c: List[Tuple[Int, Int]] = [
        (100, 0), (100, 700), (200, 700), (200, hi), (500, hi), (500, 700),
        (600, 700), (600, 0), (500, 0), (500, lo), (200, lo), (200, 0),
    ]
    var cs = List[List[Tuple[Int, Int]]]()
    cs.append(c^)
    return build_simple_glyf(cs)


def latin_glyphs() -> List[List[UInt8]]:
    var ocontour: List[Tuple[Int, Int]] = [(100, -18), (100, 718), (600, 718), (600, -18)]
    var icontour: List[Tuple[Int, Int]] = [(190, 72), (510, 72), (510, 628), (190, 628)]
    var ocs = List[List[Tuple[Int, Int]]]()
    ocs.append(ocontour^)
    ocs.append(icontour^)
    var dot: List[Tuple[Int, Int]] = [(250, 350)]
    var dcs = List[List[Tuple[Int, Int]]]()
    dcs.append(dot^)
    var out = List[List[UInt8]]()
    out.append(List[UInt8]())
    out.append(h_glyph(310, 400))
    out.append(build_simple_glyf(ocs))
    out.append(h_glyph(350, 380))
    out.append(build_simple_glyf(dcs))
    return out^


def test_autohint_snaps_baseline_cap_stems_and_preserves_x() raises:
    var cmap: List[Tuple[Int, Int]] = [(0x48, 1), (0x4F, 2), (0x58, 3), (0x5A, 4)]
    var data = build_ttf(latin_glyphs(), cmap, List[UInt8](), False, True)
    var font = FontRef(data.copy())
    var glyf = GlyphScratch()
    var cff = CffScratch()
    var hint = HintScratch()
    var bads: List[Float32] = [0.0, -4.0, nan[DType.float32](), inf[DType.float32]()]
    var bad_modes: List[Int] = [HM_AUTO_LIGHT, HM_AUTO_FALLBACK]
    for bad in bads:
        for mode in bad_modes:
            var msg = String("ok")
            try:
                _ = new_hint_instance(font, bad, List[Int16](), mode)
            except e:
                msg = String(e)
            assert_equal(msg, err_text(HE_INVALID_PPEM))

    var inst = new_hint_instance(font, 16.0, List[Int16](), HM_AUTO_LIGHT)
    assert_equal(inst.mode(), HM_AUTO_LIGHT)
    assert_equal(inst.effective_mode(), HM_AUTO_LIGHT)
    assert_true(inst.uses_autohint() and inst.is_enabled())
    var am = inst.autohint.value().copy()
    assert_true(am.suppress_overshoot and am.zone_count >= 3)

    var sh = Rec()
    var sr = Rec()
    var mh = outline_glyph_hinted(font, inst, 1, glyf, hint, sh)
    var mr = outline_glyph_scaled(font, 1, List[Int16](), 0.016, glyf, cff, sr)
    assert_equal(mh.advance_width.to_bits(), mr.advance_width.to_bits())
    assert_same_x(sh, sr)
    var yh = unique_y(sh)
    assert_equal(len(yh), 4)
    var expect: List[Float32] = [0.0, 5.0, 6.0, 11.0]
    for i in range(4):
        assert_true(abs(yh[i] - expect[i]) < 1e-4)

    # Round 'O' overshoot (0.288 px < 0.75 px) snaps flat at 16 ppem; preserved at 60 ppem.
    var sink_bo = Rec()
    var bo = outline_glyph_hinted(font, inst, 2, glyf, hint, sink_bo).bbox.value().copy()
    assert_true(abs(bo.y_min) < 1e-4 and abs(bo.y_max - 11.0) < 1e-4)
    var i60 = new_hint_instance(font, 60.0, List[Int16](), HM_AUTO_LIGHT)
    assert_false(i60.autohint.value().suppress_overshoot)
    var sink_bo60 = Rec()
    var bo60 = outline_glyph_hinted(font, i60, 2, glyf, hint, sink_bo60).bbox.value().copy()
    assert_true(abs(bo60.y_min + 1.0) < 1e-4 and abs(bo60.y_max - 43.0) < 1e-4)

    # Thin 0.3 px crossbar at 10 ppem does not collapse to 0 px.
    var i10 = new_hint_instance(font, 10.0, List[Int16](), HM_AUTO_LIGHT)
    var st = Rec()
    _ = outline_glyph_hinted(font, i10, 3, glyf, hint, st)
    var yt = unique_y(st)
    assert_true(len(yt) >= 4 and yt[2] - yt[1] >= 1.0 - 1e-4)

    # Empty and single-point contours never panic.
    for gid in [0, 4]:
        var sink_empty = Rec()
        var m = outline_glyph_hinted(font, inst, UInt16(gid), glyf, hint, sink_empty)
        assert_false(Bool(m.bbox))

    var fb = autohint_metrics_from_units_per_em(1000, 16.0)
    var empty_pts = List[XY]()
    autohint_points(fb, empty_pts, List[Bool](), List[Int](), List[Int]())
    var one = List[XY]()
    one.append(XY(1.25, 2.5))
    var one_on: List[Bool] = [True]
    autohint_points(fb, one, one_on, [0, 5], [1, 2])
    assert_equal(len(one), 1)
    assert_equal(one[0].x.to_bits(), Float32(1.25).to_bits())
    assert_equal(one[0].y.to_bits(), Float32(2.5).to_bits())
    var flat = List[XY]()
    flat.append(XY(0.0, 3.3))
    flat.append(XY(10.0, 3.3))
    flat.append(XY(nan[DType.float32](), 3.3))
    autohint_points(fb, flat, List[Bool](), [0], [3])
    assert_equal(flat[0].x.to_bits(), Float32(0.0).to_bits())

    # Stacked 0.25 px CW stems stay separated (>= 1 px each) after anchor merge (#4).
    var stk = List[XY]()
    var stk_src: List[Float32] = [
        0.0, 0.0, 0.0, 0.25, 4.0, 0.25, 4.0, 0.0,
        0.0, 0.25, 0.0, 0.5, 4.0, 0.5, 4.0, 0.25,
    ]
    for i in range(8):
        stk.append(XY(stk_src[2 * i], stk_src[2 * i + 1]))
    autohint_points(autohint_metrics_from_units_per_em(1000, 3.0), stk, List[Bool](), [0, 4], [4, 8])
    assert_true(abs(stk[1].y - 1.0) < 1e-4 and abs(stk[5].y - 2.0) < 1e-4)

    # 0.80 px overshoot is not snapped flat when zone overshoot is ~0.60 px (#5).
    var o_big_c: List[Tuple[Int, Int]] = [(100, -37), (100, 737), (600, 737), (600, -37)]
    var o_big_cs = List[List[Tuple[Int, Int]]]()
    o_big_cs.append(o_big_c^)
    var o_big_glyphs = List[List[UInt8]]()
    o_big_glyphs.append(List[UInt8]())
    o_big_glyphs.append(h_glyph(310, 400))
    o_big_glyphs.append(build_simple_glyf(o_big_cs))
    var os_cmap: List[Tuple[Int, Int]] = [(0x48, 1), (0x4F, 2)]
    var os_data = build_ttf(o_big_glyphs, os_cmap, List[UInt8](), False, True)
    var am2 = autohint_metrics_from_font(FontRef(os_data.copy()), 16.0, List[Int16]())
    assert_true(Bool(autohint_snap_blue(am2, 11.2 + 0.59, True)))
    assert_true(abs(autohint_snap_blue(am2, 11.2 + 0.59, True).value() - 11.0) < 1e-4)
    assert_false(Bool(autohint_snap_blue(am2, 11.2 + 0.80, True)))

    var prog = HintProgram(font.copy())
    assert_true(instance_from_program(prog, 16.0, List[Int16](), HM_AUTO_LIGHT).uses_autohint())


def test_autohint_fallback_dispatches_and_hints_bundled_inter() raises:
    var glyphs = latin_glyphs()
    var hc: List[Tuple[Int, Int]] = [(0x48, 1)]
    var uh = FontRef(build_ttf(glyphs.copy(), hc.copy(), List[UInt8](), False, False))
    var glyf = GlyphScratch()
    var cff = CffScratch()
    var hint = HintScratch()
    var ifb = new_hint_instance(uh, 16.0, List[Int16](), HM_AUTO_FALLBACK)
    var ial = new_hint_instance(uh, 16.0, List[Int16](), HM_AUTO_LIGHT)
    assert_equal(ifb.mode(), HM_AUTO_FALLBACK)
    assert_equal(ifb.effective_mode(), HM_AUTO_LIGHT)
    var s1 = Rec()
    var s2 = Rec()
    _ = outline_glyph_hinted(uh, ifb, 1, glyf, hint, s1)
    _ = outline_glyph_hinted(uh, ial, 1, glyf, hint, s2)
    assert_true(same_cmds(s1, s2))

    # 0x00 = SVTCA[y] (zero-arg TrueType opcode).
    var ht = FontRef(build_ttf(glyphs.copy(), hc.copy(), B([0x00]), True, False))
    var hfb = new_hint_instance(ht, 16.0, List[Int16](), HM_AUTO_FALLBACK)
    assert_false(hfb.uses_autohint())
    assert_equal(hfb.effective_mode(), HM_VERTICAL)

    var otto_tables = base_tables(1, List[Int](), List[Int](), [500])
    var otto = FontRef(build_sfnt_ver(0x4F54544F, otto_tables.tags.copy(), otto_tables.blobs.copy()))
    var ofb = new_hint_instance(otto, 16.0, List[Int16](), HM_AUTO_FALLBACK)
    assert_true(ofb.uses_autohint() and ofb.is_enabled())
    assert_equal(ofb.effective_mode(), HM_AUTO_LIGHT)

    var inter = FontRef(load_file("upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"))
    var fb = new_hint_instance(inter, 16.0, List[Int16](), HM_AUTO_FALLBACK)
    var vt = new_hint_instance(inter, 16.0, List[Int16](), HM_VERTICAL)
    var al = new_hint_instance(inter, 16.0, List[Int16](), HM_AUTO_LIGHT)
    assert_false(fb.uses_autohint())
    assert_true(al.uses_autohint())
    var cmap = inter.cmap()
    var scale = Float32(16.0) / Float32(inter.head().units_per_em)
    for cp in [0x48, 0x4F, 0x65, 0x67, 0x30]:
        var gid = cmap.map_codepoint(UInt32(cp)).value()
        var sf = Rec()
        var sv = Rec()
        var sa = Rec()
        var sr = Rec()
        _ = outline_glyph_hinted(inter, fb, gid, glyf, hint, sf)
        _ = outline_glyph_hinted(inter, vt, gid, glyf, hint, sv)
        assert_true(same_cmds(sf, sv))
        var ma = outline_glyph_hinted(inter, al, gid, glyf, hint, sa)
        var mr = outline_glyph_scaled(inter, gid, List[Int16](), scale, glyf, cff, sr)
        assert_equal(ma.advance_width.to_bits(), mr.advance_width.to_bits())
        assert_same_x(sa, sr)
        if cp == 0x48:
            var b = ma.bbox.value().copy()
            assert_true(abs(b.y_min - round(b.y_min)) < 1e-4)
            assert_true(abs(b.y_max - round(b.y_max)) < 1e-4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
