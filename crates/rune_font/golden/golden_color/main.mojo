# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/color/ (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mojo side of the COLR golden. Reads f<N>.bin fixtures written by the Rust oracle (main.rs)
and prints the same painter trace and glyph bounds; floats are printed as u32 bit patterns.
Usage: run golden_color/run.sh (it passes the work directory with the fixtures).
"""
from std.sys import argv
from rune_font.be import ERR_COMPOSITE, ERR_GLYPH_ID, ERR_OVERFLOW, ERR_UNSUPPORTED, Rect
from rune_font.sfnt import FontRef
from rune_font.color.paint import ColorStop
from rune_font.color.mod import (
    Affine2D,
    Brush,
    ColorRecorder,
    Extend,
    PaintOp,
    colr_glyph_bounds,
    colr_paint_glyph,
)
from rune_font.color.paint import composite_mode_to_u8


comptime FONTS = 60
comptime GLYPHS = 10


def bits(x: Float32) -> String:
    return String(UInt32(x.to_bits()))


def tr6(t: Affine2D) -> String:
    return (
        bits(t.xx) + " " + bits(t.yx) + " " + bits(t.xy) + " " + bits(t.yy) + " " + bits(t.dx) + " " + bits(t.dy)
    )


def extend_u8(e: Extend) -> String:
    if e == Extend.Pad:
        return "0"
    if e == Extend.Repeat:
        return "1"
    return "2"


def stops_text(stops: List[ColorStop]) -> String:
    var s = String("[")
    for st in stops:
        s += bits(st.stop_offset) + ":" + String(st.palette_index) + ":" + bits(st.alpha) + " "
    return s + "]"


def brush_text(b: Brush) -> String:
    match b:
        case Brush.Solid(s):
            return "S " + String(s.palette_index) + " " + bits(s.alpha)
        case Brush.LinearGradient(g):
            return (
                "Lin " + bits(g.p0.x) + " " + bits(g.p0.y) + " " + bits(g.p1.x) + " " + bits(g.p1.y)
                + " " + stops_text(g.color_stops) + " " + extend_u8(g.extend)
            )
        case Brush.RadialGradient(g):
            return (
                "Rad " + bits(g.c0.x) + " " + bits(g.c0.y) + " " + bits(g.r0) + " " + bits(g.c1.x)
                + " " + bits(g.c1.y) + " " + bits(g.r1) + " " + stops_text(g.color_stops) + " " + extend_u8(g.extend)
            )
        case Brush.SweepGradient(g):
            return (
                "Swp " + bits(g.c0.x) + " " + bits(g.c0.y) + " " + bits(g.start_angle) + " " + bits(g.end_angle)
                + " " + stops_text(g.color_stops) + " " + extend_u8(g.extend)
            )


def op_line(op: PaintOp) -> String:
    match op:
        case PaintOp.PushTransform(t):
            return "  T " + tr6(t)
        case PaintOp.PopTransform():
            return "  pT"
        case PaintOp.PushClipGlyph(g):
            return "  cg " + String(g)
        case PaintOp.PushClipBox(c):
            return "  cb " + bits(c.x_min) + " " + bits(c.y_min) + " " + bits(c.x_max) + " " + bits(c.y_max)
        case PaintOp.PopClip():
            return "  pc"
        case PaintOp.Fill(b):
            return "  F " + brush_text(b)
        case PaintOp.FillGlyph(f):
            var tt = String("-")
            if f.brush_transform:
                tt = "t " + tr6(f.brush_transform.value())
            return "  G " + String(f.glyph) + " " + tt + " " + brush_text(f.brush)
        case PaintOp.PushLayer(m):
            return "  L " + String(Int(composite_mode_to_u8(m)))
        case PaintOp.PopLayer():
            return "  pL"


def err_name(msg: String) -> String:
    if msg == ERR_COMPOSITE:
        return "CompositeDepthExceeded"
    if msg == ERR_GLYPH_ID:
        return "InvalidGlyphId"
    if msg == ERR_UNSUPPORTED:
        return "UnsupportedFormat"
    if msg == ERR_OVERFLOW:
        return "Overflow"
    if "COLR" in msg:
        return "InvalidTable(Tag(\"COLR\"))"
    return "Unknown(" + msg + ")"


def coords_text(coords: List[Int16]) -> String:
    var s = String("[")
    for i in range(len(coords)):
        if i > 0:
            s += ", "
        s += String(coords[i])
    return s + "]"


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def main() raises:
    var args = argv()
    var dir = String(args[1])
    var coords_sets = List[List[Int16]]()
    coords_sets.append(List[Int16]())
    var c1 = List[Int16]()
    c1.append(16384)
    coords_sets.append(c1^)
    var c2 = List[Int16]()
    c2.append(-8192)
    coords_sets.append(c2^)
    var c3 = List[Int16]()
    c3.append(4000)
    coords_sets.append(c3^)
    var c4 = List[Int16]()
    c4.append(-12000)
    coords_sets.append(c4^)

    var out = String("")
    for f in range(FONTS):
        var data = read_file(dir + "/f" + String(f) + ".bin")
        var font = FontRef(data^)
        for gid in range(GLYPHS):
            for ci in range(len(coords_sets)):
                var coords = coords_sets[ci].copy()
                var rec = ColorRecorder()
                var status: String
                try:
                    if colr_paint_glyph(font, UInt16(gid), coords, rec):
                        status = "ok"
                    else:
                        status = "none"
                except e:
                    status = "err " + err_name(String(e))
                out += "f" + String(f) + " g" + String(gid) + " c" + coords_text(coords) + " " + status + "\n"
                for op in rec.ops:
                    out += op_line(op) + "\n"
                var ppem_none = colr_glyph_bounds(font, UInt16(gid), None, coords)
                if ppem_none:
                    var r = ppem_none.value()
                    out += "  bounds " + bits(r.x_min) + " " + bits(r.y_min) + " " + bits(r.x_max) + " " + bits(r.y_max) + "\n"
                else:
                    out += "  bounds none\n"
                var ppem_48 = colr_glyph_bounds(font, UInt16(gid), Optional[Float32](48.0), coords)
                if ppem_48:
                    var r = ppem_48.value()
                    out += "  bounds " + bits(r.x_min) + " " + bits(r.y_min) + " " + bits(r.x_max) + " " + bits(r.y_max) + "\n"
                else:
                    out += "  bounds none\n"
    print(out, end="")
