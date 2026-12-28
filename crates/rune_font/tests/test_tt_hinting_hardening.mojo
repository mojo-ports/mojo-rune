# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/tests/tt_hinting_hardening.rs (3 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Deviations: Rust `Vm::run` is `vm_run(vm, kind, fpgm, prep, glyph, is_composite)` with owned slices. Rust
# `run_glyph_code` (tt_hinting.rs) is not used here. Rust `run_glyph_code` takes `&mut` slices and returns the stack; here the cvt, storage and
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
from rune_font.hint.error import HintError, HE_INSTRUCTION_BUDGET, HE_INVALID_POINT_INDEX
from rune_font.hint.zone import Zone, FuncDef, func_def_empty, ON_CURVE, PROG_FONT, PROG_PREP, PROG_GLYPH
from rune_font.hint.math import Point26, PointI32, ONE_14
from rune_font.hint.state import Vm, retained_new, graphics_default, graphics_update_projection_state
from rune_font.hint.exec import vm_run
from rune_font.hint.mode import HM_VERTICAL, HM_MONO
from rune_font.hint.mod import new_hint_instance, outline_glyph_hinted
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



def build_maxp_h(num_glyphs: Int, max_storage: Int, max_stack: Int, max_ins: Int) -> List[UInt8]:
    var m = List[UInt8]()
    pu32(m, 0x00010000)
    pu16(m, num_glyphs)
    for v in [3, 1, 0, 0, 2, 0, max_storage, 0, 0, max_stack, max_ins, 0, 0]:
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


def build_pair_composite(child_gid: Int) -> List[UInt8]:
    comptime ARGS_ARE_XY_VALUES = 0x0002
    comptime MORE_COMPONENTS = 0x0020
    var g = List[UInt8]()
    pi16(g, -1)
    pi16(g, 0)
    pi16(g, 0)
    pi16(g, 100)
    pi16(g, 100)
    pu16(g, ARGS_ARE_XY_VALUES | MORE_COMPONENTS)
    pu16(g, child_gid)
    app(g, B([0, 0]))
    pu16(g, ARGS_ARE_XY_VALUES)
    pu16(g, child_gid)
    app(g, B([0, 0]))
    while len(g) % 4 != 0:
        g.append(0)
    return g^


def build_hvar_long_lsb(adv_delta: Int, lsb_delta: Int) -> List[UInt8]:
    var ivs = List[UInt8]()
    pu16(ivs, 1)
    pu32(ivs, 12)
    pu16(ivs, 1)
    pu32(ivs, 22)
    pu16(ivs, 1)
    pu16(ivs, 1)
    pi16(ivs, 0)
    pi16(ivs, 16384)
    pi16(ivs, 16384)
    pu16(ivs, 2)
    pu16(ivs, 0x8001)
    pu16(ivs, 1)
    pu16(ivs, 0)
    pi32(ivs, adv_delta)
    pi32(ivs, lsb_delta)
    var adv_map: List[Int] = [0, 0, 0, 1, 0]
    var lsb_map: List[Int] = [0, 0, 0, 1, 1]
    var map_off = 20 + len(ivs)
    var lsb_off = map_off + len(adv_map)
    var hvar = List[UInt8]()
    pu16(hvar, 1)
    pu16(hvar, 0)
    pu32(hvar, 20)
    pu32(hvar, map_off)
    pu32(hvar, lsb_off)
    pu32(hvar, 0)
    app(hvar, ivs)
    app(hvar, B(adv_map))
    app(hvar, B(lsb_map))
    return hvar^


def pack_short_glyf(glyphs: List[List[UInt8]]) -> Tuple[List[UInt8], List[UInt8]]:
    var glyf = List[UInt8]()
    var loca = List[UInt8]()
    for g in glyphs:
        pu16(loca, len(glyf) // 2)
        app(glyf, g)
    pu16(loca, len(glyf) // 2)
    return (loca^, glyf^)


def msg_run(mut vm: Vm, kind: Int, var fpgm: List[UInt8], var prep: List[UInt8], var code: List[UInt8]) -> String:
    var msg = String("ok")
    try:
        vm_run(vm, kind, fpgm^, prep^, code^, False)
    except e:
        msg = String(e)
    return msg


def test_hvar_long_word_extremes_and_extreme_projection_never_overflow() raises:
    var gs = graphics_default()
    gs.proj_vector = PointI32(-2147483648, -2147483648)
    gs.freedom_vector = PointI32(-2147483648, -2147483648)
    graphics_update_projection_state(gs)
    assert_equal(gs.fdotp, ONE_14)

    var tri = build_triangle_glyph(List[UInt8]())
    var packed = pack_short_glyf([tri.copy(), List[UInt8]()])
    var glyf_s = GlyphScratch()
    var hint = HintScratch()
    var coords: List[Int16] = [Int16(16384)]

    var deltas: List[Tuple[Int, Int]] = [(2147483647, -2147483648), (-2147483648, 2147483647)]
    for d in deltas:
        var tables = base_tables(2, List[Int](), List[Int](), [500, 500])
        tables.remove(T("maxp"))
        tables.push(T("maxp"), build_maxp_h(2, 0, 16, 0))
        tables.push(T("loca"), packed[0].copy())
        tables.push(T("glyf"), packed[1].copy())
        tables.push(T("fvar"), build_fvar_1axis())
        tables.push(T("HVAR"), build_hvar_long_lsb(d[0], d[1]))
        var font = FontRef(build_sfnt(tables.tags.copy(), tables.blobs.copy()))
        for mode in [HM_VERTICAL, HM_MONO]:
            var inst = new_hint_instance(font, 16.0, coords.copy(), mode)
            for gid in [0, 1]:
                var sink = Rec()
                var m = outline_glyph_hinted(font, inst, UInt16(gid), glyf_s, hint, sink)
                assert_true(m.advance_width - m.advance_width == 0.0)


def test_sloop_shz_iup_and_linear_fdef_scan_charge_elementary_work() raises:
    var stack = List[Int32](length=256, fill=0)
    var cvt = List[Int32](length=4, fill=0)
    var storage = List[Int32](length=4, fill=0)
    var pts = List[Tuple[Int, Int]]()
    for i in range(256):
        pts.append((i * 64, 0))
    var glyph = make_zone(pts)
    var fdefs = List[FuncDef](length=512, fill=func_def_empty())
    fdefs[0] = FuncDef(UInt32(0), UInt32(1), Int32(1000), PROG_FONT, True)
    fdefs[3] = FuncDef(UInt32(0), UInt32(1), Int32(3), PROG_FONT, True)
    fdefs[511] = FuncDef(UInt32(0), UInt32(1), Int32(4), PROG_FONT, True)
    var idefs = List[FuncDef](length=256, fill=func_def_empty())
    var fpgm = B([0x2D])  # ENDF

    var vm = Vm(
        retained_new(HM_VERTICAL, 1 << 16, 16),
        stack^,
        cvt^,
        storage^,
        Zone.new(),
        glyph^,
        fdefs^,
        idefs^,
        False,
        False,
        List[Int16](),
        0,
    )
    vm.graphics.pedantic = False
    vm.max_instructions = 1000

    var budget = err_text(HE_INSTRUCTION_BUDGET)

    # PUSHW 32767, DUP, ADD, SLOOP sets loop_counter = 65534.
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB8, 0x7F, 0xFF, 0x20, 0x60, 0x17, 0x3C])), budget)

    # Post-IUP SLOOP 65534 + FLIPPT must charge before its early-pop loop.
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0x30, 0x31, 0xB8, 0x7F, 0xFF, 0x20, 0x60, 0x17, 0x80])), budget)

    # SHP, SHPIX, and IP also charge SLOOP repetitions.
    var sloop_codes: List[List[Int]] = [
        [0xB8, 0x7F, 0xFF, 0x20, 0x60, 0x17, 0x32],
        [0xB8, 0x7F, 0xFF, 0x20, 0x60, 0x17, 0xB0, 64, 0x38],
        [0xB8, 0x7F, 0xFF, 0x20, 0x60, 0x17, 0x39],
    ]
    for c in sloop_codes:
        assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B(c)), budget)

    # SHZ, SHC, FLIPRGON, and IUP[Y] charge per point in the 256-point glyph.
    vm.max_instructions = 100
    var per_point: List[List[Int]] = [[0xB0, 0, 0x36], [0xB0, 0, 0x34], [0xB1, 0, 250, 0x81], [0x30]]
    for c in per_point:
        assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B(c)), budget)

    # Inverted (including low == high + 1) and negative FLIPRGON ranges are rejected.
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB1, 6, 5, 0x81])), err_text(HE_INVALID_POINT_INDEX, 6))
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB1, 10, 5, 0x81])), err_text(HE_INVALID_POINT_INDEX, 10))
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB8, 0xFF, 0xFE, 0xB0, 5, 0x81])), err_text(HE_INVALID_POINT_INDEX, -2))
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB0, 0, 0xB8, 0xFF, 0xFF, 0x81])), err_text(HE_INVALID_POINT_INDEX, 0))
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB0, 0, 0xB8, 0xFF, 0xFE, 0x81])), err_text(HE_INVALID_POINT_INDEX, 0))
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB1, 5, 5, 0x81])), "ok")

    # DELTAP1 and DELTAC1 charge per delta pair.
    vm.max_instructions = 50
    for op in [0x5D, 0x73]:
        var code = B([0x40, 201])
        for _ in range(200):
            code.append(0)
        code.append(100)
        code.append(UInt8(op))
        assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), code^), budget)

    # Non-direct FDEF hit and miss and IDEF miss charge reverse-scan steps before returning.
    vm.max_instructions = 100
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB8, 0x03, 0xE8, 0x2B])), budget)
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB8, 0x03, 0xE9, 0x2B])), budget)
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0x7B])), budget)

    # Direct-index FDEF hit costs 1 step (3 total); in-bounds miss + first reverse hit costs 2 (4 total).
    vm.max_instructions = 3
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB0, 3, 0x2B])), "ok")
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB0, 4, 0x2B])), budget)
    vm.max_instructions = 4
    assert_equal(msg_run(vm, PROG_GLYPH, fpgm.copy(), List[UInt8](), B([0xB0, 4, 0x2B])), "ok")


def count_moves_and_shifted(sfnt: List[UInt8], mut scratch: GlyphScratch, mut hint: HintScratch) raises -> Tuple[Int, Int]:
    var font = FontRef(sfnt.copy())
    var inst = new_hint_instance(font, 16.0, List[Int16](), HM_MONO)
    var sink = Rec()
    _ = outline_glyph_hinted(font, inst, 11, scratch, hint, sink)
    var moves = 0
    var shifted = 0
    var vi = 0
    for c in sink.codes:
        if c == 0:
            moves += 1
            if sink.vals[vi + 1] > 0.5:
                shifted += 1
            vi += 2
        elif c == 1:
            vi += 2
        elif c == 2:
            vi += 4
        elif c == 3:
            vi += 6
    return (moves, shifted)


def build_dag_font(leaf_ins: List[UInt8], max_storage: Int, max_stack: Int) raises -> List[UInt8]:
    var leaf = build_triangle_glyph(leaf_ins)
    var glyphs = List[List[UInt8]]()
    glyphs.append(leaf^)
    for i in range(11):
        glyphs.append(build_pair_composite(i))
    var packed = pack_short_glyf(glyphs)
    var tables = base_tables(12, List[Int](), List[Int](), List[Int]())
    tables.remove(T("maxp"))
    tables.push(T("maxp"), build_maxp_h(12, max_storage, max_stack, len(leaf_ins)))
    tables.push(T("loca"), packed[0].copy())
    tables.push(T("glyf"), packed[1].copy())
    return build_sfnt(tables.tags.copy(), tables.blobs.copy())


def test_composite_dag_shares_single_glyph_vm_budget() raises:
    var scratch = GlyphScratch()
    var hint = HintScratch()

    # Case 1: 11-level DAG (2,048 leaves) shares the 1,000,000-instruction budget.
    var busy_leaf = B([0xB8, 0x4E, 0x20, 0x17, 0x3C, 0x00, 0xB1, 0, 64, 0x38])
    var busy_sfnt = build_dag_font(busy_leaf, 0, 16)
    var r1 = count_moves_and_shifted(busy_sfnt.copy(), scratch, hint)
    assert_equal(r1[0], 2048)
    assert_equal(r1[1], 49)
    # A subsequent outline call receives a fresh per-glyph budget.
    var r2 = count_moves_and_shifted(busy_sfnt.copy(), scratch, hint)
    assert_equal(r2[0], 2048)
    assert_equal(r2[1], 49)

    # Case 2: large storage buffer charges copy setup cost ((65535 + 4) / 16 = 4096) per leaf.
    var shift_leaf = B([0x00, 0xB1, 0, 64, 0x38])
    var copy_sfnt = build_dag_font(shift_leaf, 65535, 128)
    var r3 = count_moves_and_shifted(copy_sfnt.copy(), scratch, hint)
    assert_equal(r3[0], 2048)
    assert_equal(r3[1], 243)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
