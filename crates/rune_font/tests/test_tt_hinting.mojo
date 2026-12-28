# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/tests/tt_hinting.rs (12 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Deviations: Rust `run_glyph_code` takes `&mut` slices and returns the stack; here the cvt, storage and
# glyph buffers are moved in and returned in `RunOut`. Rust `Result<_, HintError>` assertions compare the
# error text (`String(HintError)`), since Mojo HintError is a (kind, val, text) value. `Vm::stack_values()`
# is `stack[:sp]`.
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


# ---------- tests ----------

def test_fixed_point_math_and_rounding() raises:
    assert_equal(mul_div(100, 64, 50), 128)
    assert_equal(mul_div(-100, 3, 2), -150)
    assert_equal(mul_div(3, 1, 2), 2)
    assert_equal(mul_div_no_round(3, 1, 2), 1)
    assert_equal(mul_div_no_round(-3, 1, 2), -1)
    assert_equal(mul_div(-2147483648, 1, 1), -2147483648)
    assert_equal(mul_div_no_round(-2147483648, 1, 1), -2147483648)
    assert_equal(mul_div(10, 20, 0), 0x7FFFFFFF)

    assert_equal(mul_26dot6(96, 128), 192)
    assert_equal(div_26dot6(192, 96), 128)
    assert_equal(mul14(64, 0x4000), 64)
    assert_equal(dot14(64, 128, 0x4000, 0), 64)
    assert_equal(dot14(64, 128, 0, 0x4000), 128)

    var nx = normalize14(0x4000, 0)
    assert_equal(nx.x, 0x4000)
    assert_equal(nx.y, 0)
    var ny = normalize14(0, -100)
    assert_equal(ny.x, 0)
    assert_equal(ny.y, -0x4000)
    var nz = normalize14(0, 0)
    assert_equal(nz.x, 0)
    assert_equal(nz.y, 0)
    var nd = normalize14(100, 100)
    assert_true(abs(nd.x - 11585) <= 2)
    assert_true(abs(nd.y - 11585) <= 2)

    var round_modes: List[Int] = [ROUND_GRID, ROUND_HALF_GRID, ROUND_DOUBLE_GRID, ROUND_DOWN_TO_GRID, ROUND_UP_TO_GRID, ROUND_OFF]
    var round_in: List[List[Int]] = [[0, 32, -32, 50], [0, 32, -32, 64], [0, 16, 32, 50], [0, 32, -32, 64], [0, 1, -1, 64], [0, 17, -19]]
    var round_out: List[List[Int]] = [[0, 64, -64, 64], [32, 32, -32, 96], [0, 32, 32, 64], [0, 0, 0, 64], [0, 64, -64, 64], [0, 17, -19]]
    for ci in range(len(round_modes)):
        var rs = RoundState.default_state()
        rs.mode = round_modes[ci]
        for i in range(len(round_in[ci])):
            assert_equal(rs.round(Int32(round_in[ci][i])), Int32(round_out[ci][i]))

    # SROUND: period = 1px (0x40), phase = 0.5px (0x20), threshold = 0/8 (0x04)
    var sr = RoundState.default_state()
    sr.set_super(0x40 | 0x20 | 0x04, False)
    assert_equal(sr.mode, ROUND_SUPER)
    assert_equal(sr.period, 64)
    assert_equal(sr.phase, 32)
    assert_equal(sr.threshold, 0)
    assert_equal(sr.round(64), 32)

    # S45ROUND: period = sqrt(2)/2 px (0x2D41 >> 8 = 45)
    var sr45 = RoundState.default_state()
    sr45.set_super(0x40 | 0x08, True)
    assert_equal(sr45.mode, ROUND_SUPER45)
    assert_equal(sr45.period, 45)
    assert_equal(sr45.round(45), 45)


def test_gasp_table_parsing() raises:
    var raw = List[UInt8]()
    pu16(raw, 1)
    pu16(raw, 3)
    pu16(raw, 8)
    pu16u(raw, GASP_DOGRAY | GASP_SYMMETRIC_SMOOTHING)
    pu16(raw, 16)
    pu16u(raw, GASP_GRIDFIT | GASP_DOGRAY | GASP_SYMMETRIC_GRIDFIT)
    pu16(raw, 0xFFFF)
    pu16u(raw, GASP_GRIDFIT | GASP_DOGRAY | GASP_SYMMETRIC_GRIDFIT | GASP_SYMMETRIC_SMOOTHING)

    var gasp = Gasp.parse(raw.copy())
    assert_equal(gasp.len(), 3)
    assert_false(gasp.is_empty())
    assert_equal(gasp.behavior(6), GASP_DOGRAY | GASP_SYMMETRIC_SMOOTHING)
    assert_equal(gasp.behavior(8), GASP_DOGRAY | GASP_SYMMETRIC_SMOOTHING)
    assert_equal(gasp.behavior(12), GASP_GRIDFIT | GASP_DOGRAY | GASP_SYMMETRIC_GRIDFIT)
    assert_equal(gasp.behavior(48), 0x000F)

    var bad_ver = List[UInt8]()
    pu16(bad_ver, 2)
    pu16(bad_ver, 0)
    var raised = False
    try:
        _ = Gasp.parse(bad_ver.copy())
    except:
        raised = True
    assert_true(raised)
    raised = False
    try:
        _ = Gasp.parse(B([0, 1]))
    except:
        raised = True
    assert_true(raised)

    var tables = base_tables(1, List[Int](), List[Int](), [500])
    tables.push(T("gasp"), raw^)
    var font = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))
    assert_equal(gasp_behavior(font, 8), 0x000A)
    assert_equal(gasp_behavior(font, 16), 0x0007)
    assert_equal(gasp_behavior(font, 32), 0x000F)


def test_vm_arithmetic_stack_control_flow_and_calls() raises:
    var cvt = List[Int32]()
    cvt.append(100)
    cvt.append(200)
    cvt.append(300)
    cvt.append(400)
    var storage = List[Int32](length=4, fill=0)
    var glyph = make_zone([(0, 0)])

    var code = B([
        0xB1, 10, 20,
        0x60,
        0xB0, 5,
        0x61,
        0xB9, 0x00, 192, 0x00, 96,
        0x62,
        0xB8, 0x00, 96,
        0x63,
        0xB0, 2, 0x23, 0x42,
        0xB0, 2, 0x43,
        0xB0, 2, 0x25,
        0xB0, 2, 0x25,
        0x50,
        0x58,
        0xB0, 7,
        0x1B,
        0xB0, 9,
        0x59,
    ])
    var r = run_glyph_code(HM_VERTICAL, 16, List[UInt8](), List[UInt8](), code^, cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(len(r.stack), 3)
    assert_equal(r.stack[0], 25)
    assert_equal(r.stack[1], 192)
    assert_equal(r.stack[2], 7)
    assert_equal(r.storage[2], 192)

    # FDEF 0: ADD; ENDF; IDEF 0x95: PUSHB 42; ENDF
    var fpgm = B([0xB0, 0, 0x2C, 0x60, 0x2D, 0xB0, 0x95, 0x89, 0xB0, 42, 0x2D])
    var call_code = B([
        0xB3, 1, 2, 3, 4,
        0xB1, 3, 0, 0x2A,
        0xB0, 5, 0xB0, 0, 0x2B,
        0x95,
        0x60,
    ])
    var r2 = run_glyph_code(HM_VERTICAL, 16, fpgm.copy(), List[UInt8](), call_code^, cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(len(r2.stack), 1)
    assert_equal(r2.stack[0], 57)

    var jmp_code = B([0xB0, 3, 0x1C, 0xB0, 99, 0xB0, 11])
    var r3 = run_glyph_code(HM_VERTICAL, 16, List[UInt8](), List[UInt8](), jmp_code^, cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(len(r3.stack), 1)
    assert_equal(r3.stack[0], 11)


def test_vm_getinfo_v40_flags() raises:
    var selector = (
        GETINFO_SEL_VERSION
        | GETINFO_SEL_CLEARTYPE
        | GETINFO_SEL_SUBPIXEL_POS
        | GETINFO_SEL_SYMMETRIC
        | GETINFO_SEL_GRAYSCALE_CLEARTYPE
    )
    var hi = Int((selector >> 8) & 0xFF)
    var lo = Int(selector & 0xFF)
    var code = B([0xB8, hi, lo, 0x88])
    var cvt = List[Int32]()
    var storage = List[Int32]()
    var glyph = make_zone([(0, 0)])

    var vert = run_glyph_code(HM_VERTICAL, 16, List[UInt8](), List[UInt8](), code.copy(), cvt.copy(), storage.copy(), glyph.copy())
    assert_true(vert.bc)
    assert_equal(len(vert.stack), 1)
    assert_equal(
        vert.stack[0],
        GETINFO_VERSION | GETINFO_RES_CLEARTYPE | GETINFO_RES_SUBPIXEL_POS | GETINFO_RES_SYMMETRIC | GETINFO_RES_GRAYSCALE_CLEARTYPE,
    )

    var lcd = run_glyph_code(HM_SMOOTH_LCD, 16, List[UInt8](), List[UInt8](), code.copy(), cvt.copy(), storage.copy(), glyph.copy())
    assert_true(lcd.bc)
    assert_equal(len(lcd.stack), 1)
    assert_equal(lcd.stack[0], GETINFO_VERSION | GETINFO_RES_CLEARTYPE | GETINFO_RES_SUBPIXEL_POS | GETINFO_RES_SYMMETRIC)

    var mono = run_glyph_code(HM_MONO, 16, List[UInt8](), List[UInt8](), code.copy(), cvt.copy(), storage.copy(), glyph.copy())
    assert_false(mono.bc)
    assert_equal(len(mono.stack), 1)
    assert_equal(mono.stack[0], GETINFO_VERSION)


def test_vm_iup_shpix_and_deltap_v40_backcompat() raises:
    var glyph = make_zone([(10, 0), (100, 64), (200, 128)])
    glyph.tags[0] |= TOUCH_Y
    glyph.tags[2] |= TOUCH_Y
    var code = B([
        0x01,
        0xB1, 0, 64, 0x38,
        0x00,
        0xB1, 0, 64, 0x38,
        0x30,
        0x31,
        0xB2, 0x7F, 0, 1, 0x5D,
    ])
    var cvt = List[Int32]()
    var storage = List[Int32]()
    var r = run_glyph_code(HM_VERTICAL, 16, List[UInt8](), List[UInt8](), code.copy(), cvt.copy(), storage.copy(), glyph^)
    assert_equal(r.glyph.cur[0].x, 10)
    assert_equal(r.glyph.cur[0].y, 64)
    assert_equal(r.glyph.cur[1].y, 96)
    assert_equal(r.glyph.cur[2].y, 128)

    var mono = make_zone([(10, 0), (100, 64), (200, 128)])
    mono.tags[0] |= TOUCH_Y
    mono.tags[2] |= TOUCH_Y
    var rm = run_glyph_code(HM_MONO, 16, List[UInt8](), List[UInt8](), code^, cvt^, storage^, mono^)
    assert_equal(rm.glyph.cur[0].x, 74)
    assert_equal(rm.glyph.cur[0].y, 128)
    assert_equal(rm.glyph.cur[1].y, 96)


def test_vm_rejects_infinite_loops_and_out_of_bounds() raises:
    var cvt = List[Int32](length=2, fill=0)
    var storage = List[Int32](length=2, fill=0)
    var glyph = make_zone([(0, 0), (64, 64)])

    var msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB8, 0xFF, 0xFD, 0x1C]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_INSTRUCTION_BUDGET))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB0, 5, 0x45]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_INVALID_CVT_INDEX, 5))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB1, 9, 42, 0x44]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_INVALID_CVT_INDEX, 9))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB0, 4, 0x43]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_INVALID_STORAGE_INDEX, 4))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB1, 7, 1, 0x42]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_INVALID_STORAGE_INDEX, 7))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB0, 9, 0x2E]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_INVALID_POINT_INDEX, 9))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB0, 0, 0x2C, 0x2D]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_DEFINITION_IN_GLYPH))

    var rec_fpgm = B([0xB0, 0, 0x2C, 0xB0, 0, 0x2B, 0x2D])
    msg = expect_run_err(HM_VERTICAL, 16, rec_fpgm^, B([0xB0, 0, 0x2B]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_CALL_STACK_OVERFLOW))

    msg = expect_run_err(HM_VERTICAL, 16, List[UInt8](), B([0xB1, 64, 0, 0x62]), cvt.copy(), storage.copy(), glyph.copy())
    assert_equal(msg, err_text(HE_DIVIDE_BY_ZERO))


def test_bundled_inter_and_ibm_plex_mono_hint_cleanly() raises:
    var names = List[String]()
    names.append("upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf")
    names.append("upstream/src/crates/rune-text-fonts/assets/IBMPlexMono-Regular.ttf")
    var expected_fdefs: List[Int] = [140, 10]
    var expected_gasp: List[UInt16] = [0x000F, 0x0007]
    var chars = List[UInt32]()
    for c in "Heg0123456789@#&\u00C0\u00E9\u00F1 ".codepoints():
        chars.append(UInt32(Int(c.to_u32())))
    for k in range(2):
        var data = load_file(names[k])
        var font = FontRef(data^)
        assert_true(has_hinting(font))
        assert_equal(gasp_behavior(font, 16), expected_gasp[k])
        var prog = HintProgram(font)
        assert_true(prog.has_hinting())
        assert_true(prog.cvt_len() > 0)

        var raised = False
        try:
            _ = new_hint_instance(font, 0.0, List[Int16](), HM_VERTICAL)
        except e:
            raised = String(e) == err_text(HE_INVALID_PPEM)
        assert_true(raised)

        var cmap = font.cmap()
        var glyf = GlyphScratch()
        var hint = HintScratch()
        var modes: List[Int] = [HM_NONE, HM_VERTICAL, HM_SMOOTH_LCD, HM_MONO]
        for mode in modes:
            var inst = new_hint_instance(font, 16.0, List[Int16](), mode)
            if mode != HM_NONE:
                assert_equal(inst.function_count(), expected_fdefs[k])
                assert_true(inst.is_enabled())
            for cp in chars:
                var gid = cmap.map_codepoint(cp)
                if not gid:
                    continue
                var sink = Rec()
                var gm = outline_glyph_hinted(font, inst, gid.value(), glyf, hint, sink)
                assert_true(gm.advance_width == gm.advance_width)
                if cp != 0x20:
                    assert_true(len(sink.codes) > 0)

        # HintMode::None must match outline_glyph_scaled for 'H'.
        var gid_h = cmap.map_codepoint(0x48).value()
        var inst_none = new_hint_instance(font, 16.0, List[Int16](), HM_NONE)
        var s_hint = Rec()
        var s_scaled = Rec()
        _ = outline_glyph_hinted(font, inst_none, gid_h, glyf, hint, s_hint)
        var scale = Float32(16.0) / Float32(font.head().units_per_em)
        var cff = CffScratch()
        _ = outline_glyph_scaled(font, gid_h, List[Int16](), scale, glyf, cff, s_scaled)
        assert_true(same_cmds(s_hint, s_scaled))

    # IBMPlexMono at 8px: prep sets INSTCTRL bit 0, disabling glyph hinting.
    var ibm = FontRef(load_file(names[1]))
    var inst8 = new_hint_instance(ibm, 8.0, List[Int16](), HM_VERTICAL)
    assert_false(inst8.is_enabled())
    var glyf8 = GlyphScratch()
    var hint8 = HintScratch()
    var sink8 = Rec()
    _ = outline_glyph_hinted(ibm, inst8, 1, glyf8, hint8, sink8)

    # Variable font (InterVariable.ttf) with non-zero coords (F2Dot14 0.5 = 8192).
    var iv = FontRef(load_file("upstream/src/themes/opencode/assets/fonts/InterVariable.ttf"))
    var inst_iv = new_hint_instance(iv, 16.0, coords1(8192), HM_VERTICAL)
    var gid_a = iv.cmap().map_codepoint(0x41).value()
    var sink_iv = Rec()
    var m_iv = outline_glyph_hinted(iv, inst_iv, gid_a, glyf8, hint8, sink_iv)
    assert_true(m_iv.advance_width > 0.0)
    assert_true(len(sink_iv.codes) > 0)

    # Minimal unhinted font reports no hinting.
    var tables = base_tables(1, List[Int](), List[Int](), [500])
    var loca = List[UInt8]()
    pu32(loca, 0)
    pu32(loca, 0)
    var glyf_bytes = List[UInt8]()
    pi16(glyf_bytes, 0)
    tables.push(T("loca"), loca^)
    tables.push(T("glyf"), glyf_bytes^)
    var unhinted = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))
    assert_false(has_hinting(unhinted))
    assert_equal(gasp_behavior(unhinted, 16), 0)


def test_linear_advance_at_fractional_ppem_for_ibm_plex_mono() raises:
    var font = FontRef(load_file("upstream/src/crates/rune-text-fonts/assets/IBMPlexMono-Regular.ttf"))
    var gid_h = font.cmap().map_codepoint(0x48).value()
    var glyf = GlyphScratch()
    var hint = HintScratch()
    var modes: List[Int] = [HM_VERTICAL, HM_SMOOTH_LCD]
    for mode in modes:
        var inst = new_hint_instance(font, 16.5, List[Int16](), mode)
        var sink = Rec()
        var m = outline_glyph_hinted(font, inst, gid_h, glyf, hint, sink)
        assert_true(abs(m.advance_width - 9.9) < 0.001)

    var inst_mono = new_hint_instance(font, 16.5, List[Int16](), HM_MONO)
    var sink_mono = Rec()
    var m_mono = outline_glyph_hinted(font, inst_mono, gid_h, glyf, hint, sink_mono)
    assert_true(abs(m_mono.advance_width - 9.9) > 0.05)


def test_skipped_instructions_count_toward_budget_and_stack_resets() raises:
    var stack = List[Int32](length=16, fill=0)
    var glyph = make_zone([(0, 0)])
    var fdefs = List[FuncDef](length=4, fill=func_def_empty())
    var idefs = List[FuncDef](length=2, fill=func_def_empty())
    var vm = Vm(
        retained_new(HM_VERTICAL, 1 << 16, 16),
        stack^,
        List[Int32](),
        List[Int32](),
        Zone.new(),
        glyph^,
        fdefs^,
        idefs^,
        True,
        True,
        List[Int16](),
        0,
    )

    # Stack must reset to empty between runs.
    vm_run(vm, PROG_GLYPH, List[UInt8](), List[UInt8](), B([0xB0, 99]), False)
    assert_equal(vm.sp, 1)
    assert_equal(vm.stack[0], 99)
    vm_run(vm, PROG_GLYPH, List[UInt8](), List[UInt8](), List[UInt8](), False)
    assert_equal(vm.sp, 0)

    # Large skipped IF branch must exhaust max_instructions.
    var big_if = B([0xB0, 0, 0x58])
    for _ in range(20):
        big_if.append(0x7F)
    big_if.append(0x59)
    vm.max_instructions = 8
    var msg = String("ok")
    try:
        vm_run(vm, PROG_GLYPH, List[UInt8](), List[UInt8](), big_if^, False)
    except e:
        msg = String(e)
    assert_equal(msg, err_text(HE_INSTRUCTION_BUDGET))

    # Large skipped FDEF body must also exhaust max_instructions.
    var big_fdef = B([0xB0, 0, 0x2C])
    for _ in range(20):
        big_fdef.append(0x7F)
    big_fdef.append(0x2D)
    msg = String("ok")
    try:
        vm_run(vm, PROG_FONT, big_fdef^, List[UInt8](), List[UInt8](), False)
    except e:
        msg = String(e)
    assert_equal(msg, err_text(HE_INSTRUCTION_BUDGET))


def build_triangle_glyph(ins: List[UInt8]) -> List[UInt8]:
    var g = List[UInt8]()
    pi16(g, 1)
    pi16(g, 0)
    pi16(g, 0)
    pi16(g, 100)
    pi16(g, 100)
    pu16(g, 2)
    pu16(g, len(ins))
    app(g, ins)
    app(g, B([0x31, 0x33, 0x27, 100, 50, 100]))
    while len(g) % 4 != 0:
        g.append(0)
    return g^


def build_maxp_v1(num_glyphs: Int, max_ins: Int, max_stack: Int) -> List[UInt8]:
    var m = List[UInt8]()
    pu32(m, 0x00010000)
    pu16(m, num_glyphs)
    for v in [3, 1, 0, 0, 2, 0, 0, 0, 0, max_stack, max_ins, 0, 0]:
        pu16(m, v)
    return m^


def build_fvar_1axis() -> List[UInt8]:
    var f = List[UInt8]()
    for v in [1, 0, 16, 2, 1, 20, 0, 4]:
        pu16(f, v)
    app(f, B([0x77, 0x67, 0x68, 0x74]))  # "wght"
    pi32(f, 100 << 16)
    pi32(f, 400 << 16)
    pi32(f, 900 << 16)
    pu16(f, 0)
    pu16(f, 256)
    return f^


def build_var_gvar_1glyph(pp1_dx: Int) -> List[UInt8]:
    var gdata = List[UInt8]()
    pu16(gdata, 1)
    pu16(gdata, 10)
    pu16(gdata, 6)
    pu16(gdata, 0x8000)
    pi16(gdata, 0x4000)
    gdata.append(0x83)
    gdata.append(0x40)
    pi16(gdata, pp1_dx)
    gdata.append(0x81)
    gdata.append(0x86)
    var gvar = List[UInt8]()
    pu16(gvar, 1)
    pu16(gvar, 0)
    pu16(gvar, 1)
    pu16(gvar, 0)
    pu32(gvar, 0)
    pu16(gvar, 1)
    pu16(gvar, 1)
    pu32(gvar, 28)
    pu32(gvar, 0)
    pu32(gvar, len(gdata))
    app(gvar, gdata)
    return gvar^


def test_non_pedantic_glyph_error_retains_outline_while_prep_propagates() raises:
    var bad_ins = B([0xB1, 64, 0, 0x62])  # 64 / 0 -> DivideByZero
    var glyf = build_triangle_glyph(bad_ins)
    var loca = List[UInt8]()
    pu16(loca, 0)
    pu16(loca, len(glyf) // 2)

    var tables = base_tables(1, List[Int](), List[Int](), [600])
    tables.remove(T("maxp"))
    tables.push(T("maxp"), build_maxp_v1(1, len(bad_ins), 16))
    tables.push(T("loca"), loca.copy())
    tables.push(T("glyf"), glyf.copy())
    var font = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))
    var inst = new_hint_instance(font, 16.0, List[Int16](), HM_VERTICAL)
    var glyf_s = GlyphScratch()
    var hint = HintScratch()
    var sink = Rec()
    _ = outline_glyph_hinted(font, inst, 0, glyf_s, hint, sink)
    assert_true(len(sink.codes) > 0)

    # The same failing bytecode in `prep` must still propagate an error.
    var tables_prep = base_tables(1, List[Int](), List[Int](), [600])
    tables_prep.remove(T("maxp"))
    tables_prep.push(T("maxp"), build_maxp_v1(1, len(bad_ins), 16))
    tables_prep.push(T("prep"), bad_ins.copy())
    tables_prep.push(T("loca"), loca^)
    tables_prep.push(T("glyf"), glyf^)
    var font_prep = FontRef(build_sfnt(tables_prep.tags.copy(), tables_prep.blobs.copy()))
    var msg = String("ok")
    try:
        _ = new_hint_instance(font_prep, 16.0, List[Int16](), HM_VERTICAL)
    except e:
        msg = String(e)
    assert_equal(msg, err_text(HE_DIVIDE_BY_ZERO))


def test_hvar_metrics_do_not_double_apply_gvar_phantom_deltas() raises:
    var glyf = build_triangle_glyph(List[UInt8]())
    var loca = List[UInt8]()
    pu16(loca, 0)
    pu16(loca, len(glyf) // 2)
    var hvar = List[UInt8]()
    pu16(hvar, 1)
    pu16(hvar, 0)
    pu32(hvar, 20)
    pu32(hvar, 0)
    pu32(hvar, 0)
    pu32(hvar, 0)
    app(hvar, build_ivs([128], [0, 0]))

    var tables = base_tables(1, List[Int](), List[Int](), [640])
    set16(tables.blobs[0], 18, 1024)
    tables.remove(T("maxp"))
    tables.push(T("maxp"), build_maxp_v1(1, 0, 16))
    # Rust indexes `tables[3]` after the retain: it now refers to the cmap table.
    var cmap_idx = 3
    tables.blobs[cmap_idx][2] = 0
    tables.blobs[cmap_idx][3] = 0
    tables.push(T("loca"), loca^)
    tables.push(T("glyf"), glyf^)
    tables.push(T("fvar"), build_fvar_1axis())
    tables.push(T("gvar"), build_var_gvar_1glyph(512))
    tables.push(T("HVAR"), hvar^)
    var font_with = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))
    var coords = coords1(16384)
    var glyf_s = GlyphScratch()
    var hint = HintScratch()
    var modes: List[Int] = [HM_VERTICAL, HM_MONO]
    for mode in modes:
        var inst = new_hint_instance(font_with, 16.0, coords.copy(), mode)
        var sink = Rec()
        var m = outline_glyph_hinted(font_with, inst, 0, glyf_s, hint, sink)
        assert_true(abs(m.advance_width - 12.0) < 0.001)

    # Without HVAR the gvar pp1 delta (+512) applies: (640 + 512) * 16 / 1024 = 18.0 px.
    tables.remove(T("HVAR"))
    var font_no = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))
    var inst_no = new_hint_instance(font_no, 16.0, coords.copy(), HM_VERTICAL)
    var sink_no = Rec()
    var m_no = outline_glyph_hinted(font_no, inst_no, 0, glyf_s, hint, sink_no)
    assert_true(abs(m_no.advance_width - 18.0) < 0.001)


def test_cvar_deltas_scale_overflow_and_cff_is_enabled() raises:
    assert_true(not compute_hinted_scale(100000.0, 16, 0))
    assert_true(Bool(compute_hinted_scale(16.0, 1024, 0)))

    var otto = FontRef(build_sfnt(
        [T("head"), T("hhea"), T("maxp"), T("hmtx"), T("cmap")],
        base_tables(1, List[Int](), List[Int](), [500]).blobs.copy(),
    ))
    var otto_inst = new_hint_instance(otto, 16.0, List[Int16](), HM_VERTICAL)
    assert_false(otto_inst.is_enabled())

    var cvt = List[UInt8]()
    pi16(cvt, 64)
    pi16(cvt, 128)
    var cvar = List[UInt8]()
    pu16(cvar, 1)
    pu16(cvar, 0)
    pu16(cvar, 1)
    pu16(cvar, 14)
    pu16(cvar, 5)
    pu16(cvar, 0xA000)
    pi16(cvar, 0x4000)
    app(cvar, B([0x01, 0x00, 0x00, 0x00, 0x40]))

    var tables = base_tables(1, List[Int](), List[Int](), [500])
    set16(tables.blobs[0], 18, 1024)
    tables.remove(T("maxp"))
    tables.push(T("maxp"), build_maxp_v1(1, 0, 16))
    tables.push(T("loca"), B([0, 0, 0, 0]))
    tables.push(T("glyf"), List[UInt8]())
    tables.push(T("fvar"), build_fvar_1axis())
    tables.push(T("cvt "), cvt^)
    tables.push(T("cvar"), cvar^)
    var font = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))

    var i0 = new_hint_instance(font, 16.0, List[Int16](), HM_VERTICAL)
    assert_equal(len(i0.cvt), 2)
    assert_equal(i0.cvt[0], 64)
    assert_equal(i0.cvt[1], 128)
    var i_half = new_hint_instance(font, 16.0, coords1(8192), HM_VERTICAL)
    assert_equal(i_half.cvt[0], 96)
    assert_equal(i_half.cvt[1], 128)
    var i1 = new_hint_instance(font, 16.0, coords1(16384), HM_VERTICAL)
    assert_equal(i1.cvt[0], 128)
    assert_equal(i1.cvt[1], 128)

    # Scale overflow rejected in HintInstance::new.
    var small_tables = base_tables(1, List[Int](), List[Int](), [500])
    set16(small_tables.blobs[0], 18, 16)
    small_tables.push(T("loca"), B([0, 0, 0, 0]))
    small_tables.push(T("glyf"), List[UInt8]())
    var small = FontRef(build_sfnt(small_tables.tags.copy(), small_tables.blobs.copy()))
    var msg = String("ok")
    try:
        _ = new_hint_instance(small, 100000.0, List[Int16](), HM_VERTICAL)
    except e:
        msg = String(e)
    assert_equal(msg, err_text(HE_INVALID_PPEM))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
