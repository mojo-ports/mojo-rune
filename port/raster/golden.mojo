# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot (golden harness; new code)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden harness: renders a `.scene` file (see golden/gen_scenes.py) and writes raw B, G, R, A bytes.

    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I paint -I raster -I core -I motion raster/golden.mojo scene out.bgra [out.png]
"""
from std.sys import argv
from std.memory import bitcast
from rune_paint.types import V4, U4
from rune_paint.instance import Instance
from rune_cpu_boot.glyph_fill import ATLAS_SIZE
from rune_cpu_boot.painter import paint
from raster.png import write_bytes, write_png_bgra


def parse_hex(s: StringSpan) -> UInt32:
    var v = UInt32(0)
    for b in s.as_bytes():
        var d = UInt32(b)
        if d >= 97:
            d = d - 97 + 10
        else:
            d = d - 48
        v = (v << 4) | d
    return v


def parse_scene(text: String) raises -> Tuple[Int, Int, V4, List[Instance], Bool, List[List[UInt8]], Bool]:
    var lines = text.split("\n")
    var head = lines[0].split(" ")
    var w = Int(head[0])
    var h = Int(head[1])
    var clear = V4(Float32(Float64(String(head[2]))), Float32(Float64(String(head[3]))), Float32(Float64(String(head[4]))), Float32(Float64(String(head[5]))))
    var dither = len(head) > 6 and (Int(head[6]) & 1) != 0
    var lcd = len(head) > 6 and (Int(head[6]) & 2) != 0
    var insts = List[Instance]()
    var pages = List[List[UInt8]]()
    for n in range(1, len(lines)):
        var ln = String(lines[n])
        if ln.strip().byte_length() == 0:
            continue
        var ws = ln.split(" ")
        if ws[0] == "mask":
            var page = Int(ws[1])
            var x = Int(ws[2])
            var y = Int(ws[3])
            if page < 0 or x < 0 or y < 0 or y >= ATLAS_SIZE or x + len(ws) - 4 > ATLAS_SIZE:
                raise Error("invalid glyph mask row")
            while len(pages) <= page:
                pages.append(List[UInt8](length=ATLAS_SIZE * ATLAS_SIZE, fill=0))
            for k in range(4, len(ws)):
                pages[page][y * ATLAS_SIZE + x + k - 4] = UInt8(parse_hex(ws[k]))
            continue
        var f = List[Float32](length=28, fill=0.0)
        var u = U4(0)
        for k in range(28):
            f[k] = bitcast[DType.float32](parse_hex(ws[k]))
        for k in range(4):
            u[k] = parse_hex(ws[28 + k])
        insts.append(Instance(
            V4(f[0], f[1], f[2], f[3]), V4(f[4], f[5], f[6], f[7]), V4(f[8], f[9], f[10], f[11]), V4(f[12], f[13], f[14], f[15]),
            V4(f[16], f[17], f[18], f[19]), V4(f[20], f[21], f[22], f[23]), V4(f[24], f[25], f[26], f[27]), u,
        ))
    return (w, h, clear, insts^, dither, pages^, lcd)


def main() raises:
    var args = argv()
    var text: String
    with open(String(args[1]), "r") as fh:
        text = fh.read()
    var scene = parse_scene(text)
    var buf = paint(scene[3], scene[0], scene[1], scene[2], scene[4], glyph_pages=scene[5], lcd=scene[6])
    write_bytes(String(args[2]), buf)
    if len(args) > 3:
        write_png_bgra(String(args[3]), buf, scene[0], scene[1])
