# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/traverse_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""COLR traversal tests. Upstream builds synthetic sfnt/COLR bytes; so does this file.

Deviation: upstream `Recorder` (a `ColorPainter` impl) is `ColorRecorder`; events are compared via
`op_str` (a canonical text of each recorded op) against expected ops built with the same
constructors, so float values compare by their printed form of identical bits.
"""
from std.memory import bitcast
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import ERR_COMPOSITE, ERR_GLYPH_ID, HEAD, HHEA, MAXP, HMTX, LOCA, GLYF
from rune_font.sfnt import FontRef
from rune_font.color.mod import (
    Affine2D,
    Brush,
    ClipBox,
    Colr,
    ColorRecorder,
    CompositeMode,
    Extend,
    FOREGROUND_PALETTE_INDEX,
    MAX_COLR_DEPTH,
    PaintOp,
    Point2D,
    colr_glyph_bounds,
    colr_paint,
    colr_paint_glyph,
)
from rune_font.color.brush import SolidBrush, LinearBrush, RadialBrush, SweepBrush, tan_pi
from rune_font.color.painter import FillGlyphOp
from rune_font.color.paint import ColorStop
from rune_font.color.colr import ColrLayer
from rune_font.color.paint import composite_mode_to_u8
from rune_font.be import Rect


comptime COLR_TAG_VALUE: UInt32 = 0x434F4C52
comptime SFNT_TRUETYPE_VALUE: UInt32 = 0x0001_0000


def pu16(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pi16(mut o: List[UInt8], v: Int):
    pu16(o, v & 0xFFFF)


def pu24(mut o: List[UInt8], v: Int):
    o.append(UInt8((v >> 16) & 0xFF))
    o.append(UInt8((v >> 8) & 0xFF))
    o.append(UInt8(v & 0xFF))


def pu32(mut o: List[UInt8], v: Int):
    pu16(o, (v >> 16) & 0xFFFF)
    pu16(o, v & 0xFFFF)


def approx(a: Float32, b: Float32) -> Bool:
    var d = a - b
    if d < 0.0:
        d = -d
    return d < 1e-3


def bytes_of(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v & 0xFF))
    return out^


def pi16s(mut o: List[UInt8], vs: List[Int]):
    for v in vs:
        pi16(o, v)


def build_sfnt(var tables: List[Tuple[UInt32, List[UInt8]]]) -> List[UInt8]:
    # Sort by tag (upstream sorts with sort_unstable_by_key).
    for i in range(len(tables)):
        for j in range(len(tables) - 1 - i):
            if tables[j][0] > tables[j + 1][0]:
                var tmp = tables[j].copy()
                tables[j] = tables[j + 1].copy()
                tables[j + 1] = tmp^
    var out = List[UInt8]()
    pu32(out, Int(SFNT_TRUETYPE_VALUE))
    pu16(out, len(tables))
    for _ in range(6):
        out.append(0)
    var off = 12 + len(tables) * 16
    for t in tables:
        pu32(out, Int(t[0]))
        pu32(out, 0)
        pu32(out, off)
        pu32(out, len(t[1]))
        off += (len(t[1]) + 3) & ~3
    for t in tables:
        for b in t[1]:
            out.append(b)
        while len(out) % 4 != 0:
            out.append(0)
    return out^


def rect_glyph(x0: Int, y0: Int, x1: Int, y1: Int) -> List[UInt8]:
    var g = List[UInt8]()
    pi16s(g, [1, x0, y0, x1, y1, 3, 0])
    for _ in range(4):
        g.append(0x01)
    pi16s(g, [x0, x1 - x0, 0, x0 - x1, y0, 0, y1 - y0, y0 - y1])
    return g^


def base_font_tables(upem: Int, glyphs: List[List[UInt8]]) -> List[Tuple[UInt32, List[UInt8]]]:
    """Glyph entries with zero length stand for upstream `None`."""
    var n = len(glyphs)
    var head = List[UInt8]()
    for _ in range(54):
        head.append(0)
    head[18] = UInt8((upem >> 8) & 0xFF)
    head[19] = UInt8(upem & 0xFF)
    head[51] = 1
    var hhea = List[UInt8]()
    for _ in range(36):
        hhea.append(0)
    hhea[34] = UInt8((n >> 8) & 0xFF)
    hhea[35] = UInt8(n & 0xFF)
    var maxp = List[UInt8]()
    pu32(maxp, 0x0000_5000)
    pu16(maxp, n)
    var hmtx = List[UInt8]()
    for i in range(n):
        var lsb = 0
        var entry = glyphs[i].copy()
        if len(entry) >= 4:
            lsb = Int(Int16(Int(entry[2]) * 256 + Int(entry[3]) - (65536 if Int(entry[2]) >= 128 else 0)))
        pi16s(hmtx, [500, lsb])
    var loca = List[UInt8]()
    var glyf = List[UInt8]()
    for i in range(n):
        pu32(loca, len(glyf))
        var entry = glyphs[i].copy()
        if len(entry) > 0:
            for b in entry:
                glyf.append(b)
            if len(glyf) % 2 != 0:
                glyf.append(0)
    pu32(loca, len(glyf))
    var out = List[Tuple[UInt32, List[UInt8]]]()
    out.append((HEAD.to_u32(), head^))
    out.append((HHEA.to_u32(), hhea^))
    out.append((MAXP.to_u32(), maxp^))
    out.append((HMTX.to_u32(), hmtx^))
    out.append((LOCA.to_u32(), loca^))
    out.append((GLYF.to_u32(), glyf^))
    return out^


def build_ivs(deltas: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    pu16(out, 1)
    pu32(out, 12)
    pu16(out, 1)
    pu32(out, 22)
    pi16s(out, [1, 1, 0, 16_384, 16_384, len(deltas), 1, 1, 0])
    pi16s(out, deltas)
    return out^


def build_colr(
    version: Int,
    v0_bases: List[Tuple[Int, Int, Int]],
    v0_layers: List[Tuple[Int, Int]],
    v1_bases: List[Tuple[Int, Int]],
    v1_layers: List[Int],
    clips: List[Tuple[Int, Int, List[UInt8]]],
    ivs: Optional[List[UInt8]],
    paints: List[UInt8],
) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(14 if version == 0 else 34):
        out.append(0)
    var v0_bo = 0 if len(v0_bases) == 0 else len(out)
    for b in v0_bases:
        pi16s(out, [b[0], b[1], b[2]])
    var v0_lo = 0 if len(v0_layers) == 0 else len(out)
    for lyr in v0_layers:
        pi16s(out, [lyr[0], lyr[1]])
    var bgl_off = 0 if len(v1_bases) == 0 else len(out)
    if len(v1_bases) != 0:
        pu32(out, len(v1_bases))
        for _ in range(len(v1_bases) * 6):
            out.append(0)
    var ll_off = 0 if len(v1_layers) == 0 else len(out)
    if len(v1_layers) != 0:
        pu32(out, len(v1_layers))
        for _ in range(len(v1_layers) * 4):
            out.append(0)
    var cl_off = 0 if len(clips) == 0 else len(out)
    if len(clips) != 0:
        out.append(1)
        pu32(out, len(clips))
        var box_off = 5 + len(clips) * 7
        for c in clips:
            pi16s(out, [c[0], c[1]])
            pu24(out, box_off)
            box_off += len(c[2])
        for c in clips:
            for b in c[2]:
                out.append(b)
    var ivs_off = 0
    if ivs:
        ivs_off = len(out)
        for b in ivs.value():
            out.append(b)
    var paint_base = len(out)
    for b in paints:
        out.append(b)
    for i in range(len(v1_bases)):
        var pos = bgl_off + 4 + i * 6
        out[pos] = UInt8((v1_bases[i][0] >> 8) & 0xFF)
        out[pos + 1] = UInt8(v1_bases[i][0] & 0xFF)
        var val = paint_base + v1_bases[i][1] - bgl_off
        out[pos + 2] = UInt8((val >> 24) & 0xFF)
        out[pos + 3] = UInt8((val >> 16) & 0xFF)
        out[pos + 4] = UInt8((val >> 8) & 0xFF)
        out[pos + 5] = UInt8(val & 0xFF)
    for i in range(len(v1_layers)):
        var pos = ll_off + 4 + i * 4
        var val = paint_base + v1_layers[i] - ll_off
        out[pos] = UInt8((val >> 24) & 0xFF)
        out[pos + 1] = UInt8((val >> 16) & 0xFF)
        out[pos + 2] = UInt8((val >> 8) & 0xFF)
        out[pos + 3] = UInt8(val & 0xFF)
    out[0] = UInt8((version >> 8) & 0xFF)
    out[1] = UInt8(version & 0xFF)
    out[2] = UInt8((len(v0_bases) >> 8) & 0xFF)
    out[3] = UInt8(len(v0_bases) & 0xFF)
    pos_set32(out, 4, v0_bo)
    pos_set32(out, 8, v0_lo)
    out[12] = UInt8((len(v0_layers) >> 8) & 0xFF)
    out[13] = UInt8(len(v0_layers) & 0xFF)
    if version >= 1:
        var vals = List[Int]()
        vals.append(bgl_off)
        vals.append(ll_off)
        vals.append(cl_off)
        vals.append(0)
        vals.append(ivs_off)
        for idx in range(5):
            pos_set32(out, 14 + idx * 4, vals[idx])
    return out^


def pos_set32(mut out: List[UInt8], pos: Int, v: Int):
    out[pos] = UInt8((v >> 24) & 0xFF)
    out[pos + 1] = UInt8((v >> 16) & 0xFF)
    out[pos + 2] = UInt8((v >> 8) & 0xFF)
    out[pos + 3] = UInt8(v & 0xFF)


def colr1(bases: List[Tuple[Int, Int]], layers: List[Int], paints: List[UInt8]) -> List[UInt8]:
    var v0b = List[Tuple[Int, Int, Int]]()
    var v0l = List[Tuple[Int, Int]]()
    var clips = List[Tuple[Int, Int, List[UInt8]]]()
    return build_colr(1, v0b, v0l, bases, layers, clips, None, paints)


def push_solid(mut p: List[UInt8], pal: Int, alpha_raw: Int) -> Int:
    var off = len(p)
    p.append(2)
    pi16s(p, [pal, alpha_raw])
    return off


def push_stop(mut p: List[UInt8], off_raw: Int, pal: Int, alpha_raw: Int, vb: Optional[Int]):
    pi16s(p, [off_raw, pal, alpha_raw])
    if vb:
        pu32(p, vb.value())


def op_str(op: PaintOp) -> String:
    """Canonical text of one recorded op (bit-exact floats via String of identical values)."""
    match op:
        case PaintOp.PushTransform(t):
            return "PushTransform(" + String(t.xx) + "," + String(t.yx) + "," + String(t.xy) + "," + String(t.yy) + "," + String(t.dx) + "," + String(t.dy) + ")"
        case PaintOp.PopTransform():
            return "PopTransform"
        case PaintOp.PushClipGlyph(g):
            return "PushClipGlyph(" + String(g) + ")"
        case PaintOp.PushClipBox(cb):
            return "PushClipBox(" + String(cb.x_min) + "," + String(cb.y_min) + "," + String(cb.x_max) + "," + String(cb.y_max) + ")"
        case PaintOp.PopClip():
            return "PopClip"
        case PaintOp.Fill(b):
            return "Fill(" + brush_str(b) + ")"
        case PaintOp.FillGlyph(f):
            var t = String("-")
            if f.brush_transform:
                var a = f.brush_transform.value()
                t = "T(" + String(a.xx) + "," + String(a.yx) + "," + String(a.xy) + "," + String(a.yy) + "," + String(a.dx) + "," + String(a.dy) + ")"
            return "FillGlyph(" + String(f.glyph) + "," + t + "," + brush_str(f.brush) + ")"
        case PaintOp.PushLayer(m):
            return "PushLayer(" + String(Int(composite_mode_to_u8(m))) + ")"
        case PaintOp.PopLayer():
            return "PopLayer"


def stops_str(stops: List[ColorStop]) -> String:
    var s = String("[")
    for st in stops:
        s += "(" + String(st.stop_offset) + "," + String(st.palette_index) + "," + String(st.alpha) + ")"
    return s + "]"


def brush_str(b: Brush) -> String:
    match b:
        case Brush.Solid(s):
            return "Solid(" + String(s.palette_index) + "," + String(s.alpha) + ")"
        case Brush.LinearGradient(g):
            return "Linear(" + String(g.p0.x) + "," + String(g.p0.y) + "," + String(g.p1.x) + "," + String(g.p1.y) + "," + stops_str(g.color_stops) + "," + extend_str(g.extend) + ")"
        case Brush.RadialGradient(g):
            return "Radial(" + String(g.c0.x) + "," + String(g.c0.y) + "," + String(g.r0) + "," + String(g.c1.x) + "," + String(g.c1.y) + "," + String(g.r1) + "," + stops_str(g.color_stops) + "," + extend_str(g.extend) + ")"
        case Brush.SweepGradient(g):
            return "Sweep(" + String(g.c0.x) + "," + String(g.c0.y) + "," + String(g.start_angle) + "," + String(g.end_angle) + "," + stops_str(g.color_stops) + "," + extend_str(g.extend) + ")"


def extend_str(e: Extend) -> String:
    if e == Extend.Pad:
        return "pad"
    if e == Extend.Repeat:
        return "repeat"
    return "reflect"


def ops_str(ops: List[PaintOp]) -> String:
    var s = String("")
    for op in ops:
        s += op_str(op) + "\n"
    return s


def balanced(ops: List[PaintOp]) -> Bool:
    var t = 0
    var c = 0
    var l = 0
    for op in ops:
        match op:
            case PaintOp.PushTransform(_):
                t += 1
            case PaintOp.PopTransform():
                t -= 1
            case PaintOp.PushClipGlyph(_):
                c += 1
            case PaintOp.PushClipBox(_):
                c += 1
            case PaintOp.PopClip():
                c -= 1
            case PaintOp.PushLayer(_):
                l += 1
            case PaintOp.PopLayer():
                l -= 1
            case _:
                pass
    return t == 0 and c == 0 and l == 0


def count_push_transform(ops: List[PaintOp]) -> Int:
    var n = 0
    for op in ops:
        match op:
            case PaintOp.PushTransform(_):
                n += 1
            case _:
                pass
    return n


def font_from(var tables: List[Tuple[UInt32, List[UInt8]]]) raises -> FontRef:
    return FontRef(build_sfnt(tables^))


def no_ivs() -> Optional[List[UInt8]]:
    return None


def empty_clips() -> List[Tuple[Int, Int, List[UInt8]]]:
    return List[Tuple[Int, Int, List[UInt8]]]()


def test_colr_v0_paint_bounds_and_missing_table() raises:
    var g1 = rect_glyph(10, -20, 110, 80)
    var g2 = rect_glyph(50, 0, 210, 200)
    var glyphs = List[List[UInt8]]()
    glyphs.append(List[UInt8]())
    glyphs.append(g1.copy())
    glyphs.append(g2.copy())
    glyphs.append(List[UInt8]())
    var base = base_font_tables(1000, glyphs)
    var no_colr = build_sfnt(base.copy())
    var f_none = FontRef(no_colr^)
    var rec = ColorRecorder()
    assert_false(colr_paint_glyph(f_none, 3, List[Int16](), rec))
    assert_true(colr_glyph_bounds(f_none, 3, Optional[Float32](100.0), List[Int16]()) == None)

    var tables = base^
    var v0b = List[Tuple[Int, Int, Int]]()
    v0b.append((3, 0, 2))
    var v0l = List[Tuple[Int, Int]]()
    v0l.append((1, 0))
    v0l.append((2, Int(FOREGROUND_PALETTE_INDEX)))
    var colr = build_colr(0, v0b, v0l, List[Tuple[Int, Int]](), List[Int](), empty_clips(), None, List[UInt8]())
    tables.append((COLR_TAG_VALUE, colr^))
    var font = font_from(tables^)
    var rec2 = ColorRecorder()
    assert_false(colr_paint_glyph(font, 0, List[Int16](), rec2))
    assert_true(colr_paint_glyph(font, 3, List[Int16](), rec2))
    var expected = List[PaintOp]()
    expected.append(PaintOp.FillGlyph(FillGlyphOp(1, None, Brush.Solid(SolidBrush(0, 1.0)))))
    expected.append(
        PaintOp.FillGlyph(FillGlyphOp(2, None, Brush.Solid(SolidBrush(FOREGROUND_PALETTE_INDEX, 1.0))))
    )
    assert_equal(ops_str(rec2.ops), ops_str(expected))

    var u = colr_glyph_bounds(font, 3, None, List[Int16]())
    assert_true(u != None)
    var ub = u.value()
    assert_equal(ub.x_min, 10.0)
    assert_equal(ub.y_min, -20.0)
    assert_equal(ub.x_max, 210.0)
    assert_equal(ub.y_max, 200.0)

    var s = colr_glyph_bounds(font, 3, Optional[Float32](100.0), List[Int16]())
    assert_true(s != None)
    var sb = s.value()
    assert_true(approx(sb.x_min, 1.0) and approx(sb.y_min, -2.0) and approx(sb.x_max, 21.0) and approx(sb.y_max, 20.0))
    assert_true(colr_glyph_bounds(font, 3, Optional[Float32](0.0), List[Int16]()) == None)
    assert_true(colr_glyph_bounds(font, 3, Optional[Float32](Float32(0.0) / Float32(0.0)), List[Int16]()) == None)


def test_colr_v1_prefers_v1_clip_box_and_var_deltas() raises:
    var ivs = build_ivs([100, -50, 200, 150, 4096])
    var p = List[UInt8]()
    p.append(10)
    pu24(p, 6)
    pu16(p, 2)
    p.append(3)
    pi16s(p, [5, 8_192])
    pu32(p, 4)
    var clip2 = List[UInt8]()
    clip2.append(2)
    pi16s(clip2, [0, 0, 500, 500])
    pu32(clip2, 0)

    var glyphs = List[List[UInt8]]()
    glyphs.append(List[UInt8]())
    glyphs.append(List[UInt8]())
    glyphs.append(List[UInt8]())
    var tables = base_font_tables(1000, glyphs)
    var v0b = List[Tuple[Int, Int, Int]]()
    v0b.append((1, 0, 1))
    var v0l = List[Tuple[Int, Int]]()
    v0l.append((2, 9))
    var v1b = List[Tuple[Int, Int]]()
    v1b.append((1, 0))
    var clips = List[Tuple[Int, Int, List[UInt8]]]()
    clips.append((1, 1, clip2^))
    var colr = build_colr(1, v0b, v0l, v1b, List[Int](), clips, Optional[List[UInt8]](ivs^), p)
    tables.append((COLR_TAG_VALUE, colr^))
    var font = font_from(tables^)
    var rec = ColorRecorder()
    var coords = List[Int16]()
    coords.append(16384)
    assert_true(colr_paint_glyph(font, 1, coords, rec))
    assert_true(balanced(rec.ops))
    var expected = List[PaintOp]()
    expected.append(PaintOp.PushClipBox(ClipBox(100.0, -50.0, 700.0, 650.0)))
    expected.append(PaintOp.FillGlyph(FillGlyphOp(2, None, Brush.Solid(SolidBrush(5, 0.75)))))
    expected.append(PaintOp.PopClip())
    assert_equal(ops_str(rec.ops), ops_str(expected))

    var b = colr_glyph_bounds(font, 1, Optional[Float32](50.0), coords)
    assert_true(b != None)
    var bb = b.value()
    assert_true(approx(bb.x_min, 5.0) and approx(bb.y_min, -2.5) and approx(bb.x_max, 35.0) and approx(bb.y_max, 32.5))


def test_colr_v1_transforms_rotate_skew_scale_and_folding() raises:
    var p = List[UInt8]()
    # g1: PaintGlyph(1) -> Translate(10, 20) -> RotateAroundCenter(90 deg, 2, 3) -> Solid
    p.append(10)
    pu24(p, 6)
    pu16(p, 1)
    p.append(14)
    pu24(p, 8)
    pi16s(p, [10, 20])
    p.append(26)
    pu24(p, 10)
    pi16s(p, [8_192, 2, 3])
    _ = push_solid(p, 0, 16_384)

    # g2: SkewAroundCenter(45 deg, 0, 0, 10) -> ScaleUniformAroundCenter(0.5, 4, 8) -> Transform(I) -> Solid
    var root2 = len(p)
    p.append(30)
    pu24(p, 12)
    pi16s(p, [4_096, 0, 0, 10])
    p.append(22)
    pu24(p, 10)
    pi16s(p, [8_192, 4, 8])
    var t_off = len(p)
    p.append(12)
    pu24(p, 7)
    pu24(p, 12)
    _ = push_solid(p, 1, 16_384)
    assert_equal(len(p), t_off + 12)
    for v in [65_536, 0, 0, 65_536, 0, 0]:
        pu32(p, v)

    var bases = List[Tuple[Int, Int]]()
    bases.append((1, 0))
    bases.append((2, root2))
    var buf = colr1(bases, List[Int](), p)
    var c = Colr.parse(buf^)
    var rec = ColorRecorder()
    var no_coords = List[Int16]()
    assert_true(colr_paint(c, 1, no_coords, rec))
    var first = rec.ops[0].copy()
    var t = Affine2D.identity()
    var alpha: Float32 = 0.0
    var has_fill = False
    match first:
        case PaintOp.FillGlyph(f):
            has_fill = True
            assert_equal(f.glyph, 1)
            match f.brush:
                case Brush.Solid(s):
                    alpha = s.alpha
                    assert_equal(s.palette_index, 0)
                case _:
                    raise Error("expected solid brush")
            if f.brush_transform:
                t = f.brush_transform.value()
            else:
                raise Error("expected folded transform")
        case _:
            pass
    assert_true(has_fill)
    assert_true(approx(alpha, 1.0))
    var cp = t.apply(2.0, 3.0)
    var pp = t.apply(3.0, 3.0)
    assert_true(approx(cp[0], 12.0) and approx(cp[1], 23.0) and approx(pp[0], 12.0) and approx(pp[1], 24.0))

    var rec2 = ColorRecorder()
    assert_true(colr_paint(c, 2, no_coords, rec2))
    assert_true(balanced(rec2.ops))
    assert_equal(count_push_transform(rec2.ops), 3)
    match rec2.ops[0]:
        case PaintOp.PushTransform(skew):
            assert_true(approx(skew.xy, -1.0) and approx(skew.dx, 10.0) and approx(skew.dy, 0.0))
        case _:
            raise Error("expected skew")
    match rec2.ops[1]:
        case PaintOp.PushTransform(scale):
            assert_true(approx(scale.xx, 0.5) and approx(scale.dx, 2.0) and approx(scale.dy, 4.0))
        case _:
            raise Error("expected scale")
    assert_equal(tan_pi(0.5), 0.0)
    assert_equal(tan_pi(-0.5), 0.0)
    var near_pole = bitcast_f32(bitcast_u32(0.5) - 1)
    var tp = tan_pi(near_pole)
    var dd = tp - 10_680_707.0
    if dd < 0.0:
        dd = -dd
    assert_true(dd < 16.0)


def bitcast_u32(x: Float32) -> UInt32:
    return UInt32(x.to_bits())


def bitcast_f32(x: UInt32) -> Float32:
    return bitcast[DType.float32](x)


def test_colr_v1_gradients_var_color_line_and_sweep_angles() raises:
    var ivs = build_ivs([4_096, -8_192])
    var p = List[UInt8]()
    # 1. VarLinearGradient skewed P1=(100,50), P2=(0,100), VarColorLine unsorted stops
    var lin = len(p)
    p.append(5)
    pu24(p, 20)
    pi16s(p, [0, 0, 100, 50, 0, 100])
    pu32(p, 0xFFFF_FFFF)
    p.append(1)
    pu16(p, 2)
    push_stop(p, 12_288, 2, 16_384, Optional[Int](0xFFFF_FFFF))
    push_stop(p, 0, 1, 16_384, Optional[Int](0))  # offset += 0.25, alpha -= 0.5

    # 2. Degenerate collinear LinearGradient -> Solid
    var deg = len(p)
    p.append(4)
    pu24(p, 16)
    pi16s(p, [0, 0, 50, 0, 100, 0])
    p.append(0)
    pu16(p, 1)
    push_stop(p, 0, 7, 16_384, None)

    # 3. RadialGradient with stops [0.5, 1.5]
    var rad = len(p)
    p.append(6)
    pu24(p, 16)
    pi16s(p, [0, 0, 10, 100, 0, 30])
    p.append(0)
    pu16(p, 2)
    push_stop(p, 8_192, 0, 16_384, None)
    push_stop(p, 24_576, 1, 16_384, None)

    # 4. SweepGradient: -1.0..=-0.5 (0..=90 deg CCW) -> 270..=360 deg CW reversed stops
    var sweep = len(p)
    p.append(8)
    pu24(p, 12)
    pi16s(p, [50, 60, -16_384, -8_192])
    p.append(0)
    pu16(p, 2)
    push_stop(p, 0, 10, 16_384, None)
    push_stop(p, 16_384, 20, 16_384, None)

    # 5. SweepGradient equal angles with Repeat -> non-rendering
    var sweep_nr = len(p)
    p.append(8)
    pu24(p, 12)
    pi16s(p, [0, 0, 0, 0])
    p.append(1)
    pu16(p, 2)
    push_stop(p, 0, 0, 16_384, None)
    push_stop(p, 16_384, 1, 16_384, None)

    # 6. Zero-range Pad LinearGradient (two distinct stops at 0.5) -> hard transition
    var pad_zr = len(p)
    p.append(4)
    pu24(p, 16)
    pi16s(p, [0, 0, 100, 0, 0, 100])
    p.append(0)
    pu16(p, 2)
    push_stop(p, 8_192, 3, 16_384, None)
    push_stop(p, 8_192, 4, 16_384, None)

    var bases = List[Tuple[Int, Int]]()
    bases.append((1, lin))
    bases.append((2, deg))
    bases.append((3, rad))
    bases.append((4, sweep))
    bases.append((5, sweep_nr))
    bases.append((6, pad_zr))
    var clips = empty_clips()
    var buf = build_colr(1, List[Tuple[Int, Int, Int]](), List[Tuple[Int, Int]](), bases, List[Int](), clips, Optional[List[UInt8]](ivs^), p)
    var c = Colr.parse(buf^)
    var one = List[Int16]()
    one.append(16384)

    var r = ColorRecorder()
    assert_true(colr_paint(c, 1, one, r))
    match r.ops[0]:
        case PaintOp.Fill(b):
            match b:
                case Brush.LinearGradient(g):
                    assert_true(approx(g.p0.x, 25.0) and approx(g.p1.x, 75.0))
                    assert_equal(g.color_stops[0].palette_index, 1)
                    assert_true(approx(g.color_stops[0].stop_offset, 0.0))
                    assert_true(approx(g.color_stops[0].alpha, 0.5))
                    assert_true(approx(g.color_stops[1].stop_offset, 1.0))
                    assert_true(g.extend == Extend.Repeat)
                case _:
                    raise Error("expected linear")
        case _:
            raise Error("expected fill")

    var r2 = ColorRecorder()
    var none = List[Int16]()
    assert_true(colr_paint(c, 2, none, r2))
    var want2 = List[PaintOp]()
    want2.append(PaintOp.Fill(Brush.Solid(SolidBrush(7, 1.0))))
    assert_equal(ops_str(r2.ops), ops_str(want2))

    var r3 = ColorRecorder()
    assert_true(colr_paint(c, 3, none, r3))
    match r3.ops[0]:
        case PaintOp.Fill(b):
            match b:
                case Brush.RadialGradient(g):
                    assert_true(approx(g.c0.x, 50.0) and approx(g.r0, 20.0) and approx(g.c1.x, 150.0) and approx(g.r1, 40.0))
                    assert_true(approx(g.color_stops[0].stop_offset, 0.0) and approx(g.color_stops[1].stop_offset, 1.0))
                    assert_true(g.extend == Extend.Pad)
                case _:
                    raise Error("expected radial")
        case _:
            raise Error("expected fill")

    var r4 = ColorRecorder()
    assert_true(colr_paint(c, 4, none, r4))
    match r4.ops[0]:
        case PaintOp.Fill(b):
            match b:
                case Brush.SweepGradient(g):
                    assert_true(approx(g.c0.x, 50.0) and approx(g.c0.y, 60.0))
                    assert_true(approx(g.start_angle, 270.0) and approx(g.end_angle, 360.0))
                    assert_equal(g.color_stops[0].palette_index, 20)
                    assert_equal(g.color_stops[1].palette_index, 10)
                case _:
                    raise Error("expected sweep")
        case _:
            raise Error("expected fill")

    var r5 = ColorRecorder()
    assert_true(colr_paint(c, 5, none, r5))
    assert_equal(len(r5.ops), 0)

    var r6 = ColorRecorder()
    assert_true(colr_paint(c, 6, none, r6))
    match r6.ops[0]:
        case PaintOp.Fill(b):
            match b:
                case Brush.LinearGradient(g):
                    assert_true(approx(g.p0.x, 50.0) and approx(g.p0.y, 0.0) and approx(g.p1.x, 150.0) and approx(g.p1.y, 0.0))
                    assert_equal(len(g.color_stops), 3)
                    assert_equal(g.color_stops[0].palette_index, 3)
                    assert_equal(g.color_stops[1].palette_index, 4)
                    assert_equal(g.color_stops[2].palette_index, 4)
                    assert_true(approx(g.color_stops[0].stop_offset, 0.0))
                    assert_true(approx(g.color_stops[1].stop_offset, 0.0))
                    assert_true(approx(g.color_stops[2].stop_offset, 1.0))
                    assert_true(g.extend == Extend.Pad)
                case _:
                    raise Error("expected pad linear")
        case _:
            raise Error("expected fill")


def run_c1(layers: List[Int], paints: List[UInt8]) raises -> Tuple[Bool, String, ColorRecorder]:
    """Runs glyph 1 of a single-glyph COLR v1 table; returns (ok, error text, recorder)."""
    var rec = ColorRecorder()
    var raw = colr1(_bases1(), layers, paints)
    var c = Colr.parse(raw^)
    var none = List[Int16]()
    try:
        _ = colr_paint(c, 1, none, rec)
        return (True, String(""), rec^)
    except e:
        return (False, String(e), rec^)


def _bases1() -> List[Tuple[Int, Int]]:
    var b = List[Tuple[Int, Int]]()
    b.append((1, 0))
    return b^


def test_colr_v1_composite_all_28_modes() raises:
    for mode_u8 in range(28):
        var p = List[UInt8]()
        pi16s(p, [])
        for v in [32, 0, 0, 8, mode_u8, 0, 0, 13, 2, 0, 1, 64, 0, 2, 0, 2, 64, 0]:
            p.append(UInt8(v))
        var layers = List[Int]()
        var out = run_c1(layers, p)
        assert_true(out[0])
        var rec = out[2].copy()
        assert_true(balanced(rec.ops))
        match rec.ops[0]:
            case PaintOp.PushLayer(m):
                assert_true(m == CompositeMode.SrcOver)
            case _:
                raise Error("expected PushLayer")
        match rec.ops[1]:
            case PaintOp.Fill(b):
                assert_equal(brush_str(b), "Solid(2,1.0)")
            case _:
                raise Error("expected Fill")
        match rec.ops[2]:
            case PaintOp.PushLayer(m):
                assert_equal(Int(composite_mode_to_u8(m)), mode_u8)
            case _:
                raise Error("expected PushLayer")
        match rec.ops[3]:
            case PaintOp.Fill(b):
                assert_equal(brush_str(b), "Solid(1,1.0)")
            case _:
                raise Error("expected Fill")


def test_colr_v1_cycles_diamond_depth_cap_and_error_unwinding() raises:
    # 1. Direct self-loop on PaintTranslate (offset 0).
    var out1 = run_c1(List[Int](), bytes_of([14, 0, 0, 0, 0, 1, 0, 1]))
    assert_false(out1[0])
    assert_equal(out1[1], ERR_COMPOSITE)
    assert_true(balanced(out1[2].ops))

    # 2. Mutual ColrGlyph cycle 1 -> 2 -> 1 with ClipBox on glyph 1.
    var cb = List[UInt8]()
    cb.append(1)
    pi16s(cb, [0, 0, 10, 10])
    var bases = List[Tuple[Int, Int]]()
    bases.append((1, 0))
    bases.append((2, 3))
    var clips = List[Tuple[Int, Int, List[UInt8]]]()
    clips.append((1, 1, cb^))
    var raw = build_colr(
        1,
        List[Tuple[Int, Int, Int]](),
        List[Tuple[Int, Int]](),
        bases,
        List[Int](),
        clips,
        None,
        bytes_of([11, 0, 2, 11, 0, 1]),
    )
    var c = Colr.parse(raw^)
    var rec = ColorRecorder()
    var none = List[Int16]()
    var failed = False
    var msg = String("")
    try:
        _ = colr_paint(c, 1, none, rec)
    except e:
        failed = True
        msg = String(e)
    assert_true(failed)
    assert_equal(msg, ERR_COMPOSITE)
    assert_true(balanced(rec.ops))
    var clip_count = 0
    for op in rec.ops:
        match op:
            case PaintOp.PushClipBox(_):
                clip_count += 1
            case _:
                pass
    assert_equal(clip_count, 2)

    # 3. Shared acyclic diamond succeeds; 16-level binary diamond bomb hits MAX_COLR_NODES.
    var dag = bytes_of([1, 2, 0, 0, 0, 0])
    var shared = push_solid(dag, 3, 16_384)
    var shared_layers = List[Int]()
    shared_layers.append(shared)
    shared_layers.append(shared)
    var out_dag = run_c1(shared_layers, dag)
    assert_true(out_dag[0])
    assert_equal(len(out_dag[2].ops), 2)

    var bomb = List[UInt8]()
    var bomb_layers = List[Int]()
    for level in range(16):
        var next_off = len(bomb) + 6
        bomb.append(1)
        bomb.append(2)
        pu32(bomb, level * 2)
        bomb_layers.append(next_off)
        bomb_layers.append(next_off)
    _ = push_solid(bomb, 0, 16_384)
    var out_bomb = run_c1(bomb_layers, bomb)
    assert_false(out_bomb[0])
    assert_equal(out_bomb[1], ERR_COMPOSITE)

    # 4. Exact MAX_COLR_DEPTH (64 nodes) passes; MAX_COLR_DEPTH + 1 fails with balanced stack.
    for k in range(2):
        var n = MAX_COLR_DEPTH - 1 if k == 0 else MAX_COLR_DEPTH
        var chain = List[UInt8]()
        for _ in range(n):
            for v in [14, 0, 0, 8, 0, 1, 0, 0]:
                chain.append(UInt8(v))
        _ = push_solid(chain, 0, 16_384)
        var out_chain = run_c1(List[Int](), chain)
        assert_true(balanced(out_chain[2].ops))
        if k == 0:
            assert_true(out_chain[0])
        else:
            assert_false(out_chain[0])
            assert_equal(out_chain[1], ERR_COMPOSITE)

    # 5. ColrLayers self-cycle, Composite bg/src unwind, and PaintGlyph clip fallback.
    var self_layers = List[Int]()
    self_layers.append(0)
    var out_self = run_c1(self_layers, bytes_of([1, 1, 0, 0, 0, 0]))
    assert_false(out_self[0])
    assert_equal(out_self[1], ERR_COMPOSITE)

    var out_c = run_c1(List[Int](), bytes_of([32, 0, 0, 8, 3, 0, 0, 13, 2, 0, 0, 64, 0, 11, 0, 99]))
    assert_false(out_c[0])
    assert_equal(out_c[1], ERR_GLYPH_ID)
    assert_equal(count_layers(out_c[2].ops), 1)
    assert_equal(count_pop_layers(out_c[2].ops), 1)

    var out_d = run_c1(List[Int](), bytes_of([32, 0, 0, 8, 13, 0, 0, 11, 11, 0, 99, 2, 0, 0, 64, 0]))
    assert_false(out_d[0])
    assert_equal(out_d[1], ERR_GLYPH_ID)
    assert_equal(count_layers(out_d[2].ops), 2)
    assert_equal(count_pop_layers(out_d[2].ops), 2)

    var glyph_layers = List[Int]()
    glyph_layers.append(12)
    var out_e = run_c1(glyph_layers, bytes_of([10, 0, 0, 6, 0, 4, 1, 1, 0, 0, 0, 0, 2, 0, 2, 64, 0]))
    assert_true(out_e[0])
    assert_true(balanced(out_e[2].ops))
    var want = List[PaintOp]()
    want.append(PaintOp.PushClipGlyph(4))
    want.append(PaintOp.Fill(Brush.Solid(SolidBrush(2, 1.0))))
    want.append(PaintOp.PopClip())
    assert_equal(ops_str(out_e[2].ops), ops_str(want))


def count_layers(ops: List[PaintOp]) -> Int:
    var n = 0
    for op in ops:
        match op:
            case PaintOp.PushLayer(_):
                n += 1
            case _:
                pass
    return n


def count_pop_layers(ops: List[PaintOp]) -> Int:
    var n = 0
    for op in ops:
        match op:
            case PaintOp.PopLayer():
                n += 1
            case _:
                pass
    return n


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
