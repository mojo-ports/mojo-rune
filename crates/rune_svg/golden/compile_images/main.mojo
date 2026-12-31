# Compile-images golden (step 68.2): Mojo driver for cases.tsv, 1000 icon bodies with data: <image> rows.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the Canvas 2D plan result of every case in cases.tsv in the same text format as
src/main.rs (the Rust reference). Floats are printed as IEEE bit patterns in hex.
Corpus: cases.tsv (made by make_cases.py, seed 0x682): 1000 icon bodies whose <image> elements carry data:
URIs (valid PNG and GIF, truncated, oversized JPEG and WebP probe headers, SVG, wrong MIME, empty, external
hrefs), with wrappers. Deviation: the embedded-raster decode callback (raster_decode) is not reachable from
the public Rust API, so both sides run with default options and no DrawImage is emitted; the probe refusals
still apply.

Run from the repository root:
    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
        crates/rune_svg/golden/compile_images/main.mojo
"""

from std.memory import bitcast
from rune_svg.compile_canvas import (
    CP_COLOR,
    CP_LINEAR,
    CanvasDrawOp,
    CanvasIconPlan,
    CanvasPaint,
    CanvasStroke,
    CanvasFill,
    build_canvas_icon_plan,
)
from rune_svg.compile_ir import IconPlan
from rune_svg.compile_mod import compile_icon_plan

comptime CASES_PATH: String = "crates/rune_svg/golden/compile_images/cases.tsv"


def _hex_digits(v: UInt64, width: Int) -> String:
    var digits = "0123456789abcdef"
    var db = digits.as_bytes()
    var out = List[UInt8]()
    for _ in range(width):
        out.append(UInt8(0))
    var x = v
    for i in range(width):
        out[width - 1 - i] = db[Int(x & UInt64(15))]
        x = x >> UInt64(4)
    var s = String("")
    for b in out:
        s += chr(Int(b))
    return s


def hex64(v: Float64) -> String:
    return _hex_digits(bitcast[DType.uint64](v), 16)


def hex32(v: Float32) -> String:
    return _hex_digits(UInt64(bitcast[DType.uint32](v)), 8)


def _parse_hex(s: String) -> UInt64:
    var v = UInt64(0)
    for b in s.as_bytes():
        var d: UInt64
        if b >= UInt8(48) and b <= UInt8(57):
            d = UInt64(Int(b) - 48)
        elif b >= UInt8(97) and b <= UInt8(102):
            d = UInt64(Int(b) - 87)
        else:
            d = UInt64(Int(b) - 55)
        v = (v << UInt64(4)) | d
    return v


def _parse_dec(s: String) -> Int:
    var v = 0
    for b in s.as_bytes():
        v = v * 10 + (Int(b) - 48)
    return v


def _split(text: String, sep: String) -> List[String]:
    var out = List[String]()
    for part in text.split(sep):
        out.append(String(part))
    return out^


def paint_text(p: CanvasPaint) -> String:
    if p.kind == CP_COLOR:
        return "color:" + p.color
    var s: String
    if p.kind == CP_LINEAR:
        s = "lin:" + hex64(p.x0) + "," + hex64(p.y0) + "," + hex64(p.x1) + "," + hex64(p.y1)
    else:
        s = "rad:" + hex64(p.x0) + "," + hex64(p.y0) + "," + hex64(p.r0) + "," + hex64(p.x1) + "," + hex64(p.y1) + "," + hex64(p.r1)
    s += "["
    for st in p.stops:
        s += hex32(st.offset) + "~" + st.color + ";"
    s += "]"
    return s


def fill_line(f: CanvasFill) -> String:
    return "FILL " + String(f.rule) + " " + hex64(f.alpha) + " " + paint_text(f.paint)


def stroke_line(s: CanvasStroke) -> String:
    var dash = String("")
    if len(s.dash) == 0:
        dash = "-"
    else:
        for i in range(len(s.dash)):
            if i > 0:
                dash += ","
            dash += hex64(s.dash[i])
    return (
        "STROKE " + hex64(s.width) + " " + String(s.cap) + " " + String(s.join) + " "
        + hex64(s.miter_limit) + " " + hex64(s.alpha) + " " + dash + " "
        + hex64(s.dash_offset) + " " + paint_text(s.paint)
    )


def op_lines(mut out: String, op: CanvasDrawOp):
    var ctm = String("")
    for i in range(len(op.ctm)):
        if i > 0:
            ctm += ","
        ctm += hex64(op.ctm[i])
    out += "OP " + ctm + "\n"
    out += "PATH " + op.path + "\n"
    for c in op.clips:
        out += "CLIP " + String(c.rule) + " " + c.path + "\n"
    if op.has_fill:
        out += fill_line(op.fill) + "\n"
    if op.has_stroke:
        out += stroke_line(op.stroke) + "\n"
        if op.stroke.has_non_scaling_path:
            out += "NSPATH " + op.stroke.non_scaling_path + "\n"


def main() raises:
    var text: String
    with open(CASES_PATH, "r") as f:
        text = f.read()
    var out = String("")
    for line in _split(text, "\n"):
        if line.byte_length() == 0:
            continue
        var f = _split(line, "\t")
        if len(f) != 6:
            raise Error("bad row")
        var name = f[0]
        var view = Float32(_parse_dec(f[1]))
        var px = UInt32(_parse_dec(f[2]))
        var c = _parse_hex(f[3])
        var rgba = SIMD[DType.uint8, 4](
            UInt8((c >> UInt64(24)) & UInt64(255)),
            UInt8((c >> UInt64(16)) & UInt64(255)),
            UInt8((c >> UInt64(8)) & UInt64(255)),
            UInt8(c & UInt64(255)),
        )
        var scale = Float32(_parse_dec(f[4])) / Float32(1000.0)
        out += "CASE " + name + "\n"
        var plan_res: IconPlan
        try:
            plan_res = compile_icon_plan(f[5], SIMD[DType.float32, 4](0.0, 0.0, view, view), px, rgba, scale)
        except:
            out += "ERR\n"
            continue
        var canvas = build_canvas_icon_plan(plan_res)
        if not canvas:
            out += "NONE\n"
            continue
        var plan = canvas.value().copy()
        out += "OK px=" + String(plan.px) + " ops=" + String(len(plan.ops)) + "\n"
        for op in plan.ops:
            op_lines(out, op)
    print(out, end="")
