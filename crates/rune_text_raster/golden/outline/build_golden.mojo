# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints outline build records for diff against golden/outline/rust (the Rust driver).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_text_raster/golden/outline/build_golden.mojo <font.ttf> <glyph|synth|bounded>
Output format mirrors the Rust driver line for line (hex words, FNV-1a digests).
Run glyph, synth, and bounded against Rust with crates/rune_text_raster/golden/outline/compare_build_golden.sh <font.ttf>."""
from std.memory import bitcast
from std.sys import argv
from rune_font.sfnt import FontRef
from rune_font.glyf import GlyphScratch
from rune_svg.geom import Command, Point, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE
from rune_shape.shape_diagram import PathBudget
from rune_text_raster.outline.mod import Hinting, extract_commands, extract
from rune_text_raster.outline.build.mod import build_into
from rune_text_raster.outline.build.bounded import build_bounded_closed

comptime HEX = "0123456789abcdef"


def hex_word(v: UInt64, width: Int) -> String:
    var out = String("")
    for i in range(width):
        var shift = (width - 1 - i) * 4
        var nib = Int((v >> UInt64(shift)) & 0xF)
        out += HEX[byte=nib]
    return out


def hex_texel(t: SIMD[DType.uint32, 4]) -> String:
    return String(hex_word(UInt64(t[0]), 8), " ", hex_word(UInt64(t[1]), 8), " ",
                  hex_word(UInt64(t[2]), 8), " ", hex_word(UInt64(t[3]), 8))


def fnv(texels: List[SIMD[DType.uint32, 4]]) -> UInt64:
    var h: UInt64 = 0xcbf29ce484222325
    for t in texels:
        for lane in range(4):
            var w = UInt64(t[lane])
            for b in range(4):
                h = h ^ ((w >> UInt64(8 * b)) & 0xFF)
                h = h * 0x100000001b3
    return h


def bits4(b: SIMD[DType.float32, 4]) -> String:
    return String(hex_word(UInt64(bitcast[DType.uint32](b[0])), 8), " ",
                  hex_word(UInt64(bitcast[DType.uint32](b[1])), 8), " ",
                  hex_word(UInt64(bitcast[DType.uint32](b[2])), 8), " ",
                  hex_word(UInt64(bitcast[DType.uint32](b[3])), 8))


def dump(texels: List[SIMD[DType.uint32, 4]]):
    for t in texels:
        print(hex_texel(t))


struct Lcg(Copyable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = self.state * 6364136223846793005 + 1442695040888963407
        return self.state >> 33

    def coord(mut self) -> Float32:
        return (Float32(Int(self.next() % 801)) - 400.0) / 4.0

    def point(mut self) -> Point:
        var x = self.coord()
        var y = self.coord()
        return Point(x, y)


def synth(seed: UInt64) -> List[Command]:
    var r = Lcg(seed)
    var out: List[Command] = []
    var contours = 1 + Int(r.next() % 3)
    for _ in range(contours):
        var p = r.point()
        out.append(Command(CMD_MOVE_TO, p, Point(0.0, 0.0), Point(0.0, 0.0)))
        var segs = 1 + Int(r.next() % 6)
        for _ in range(segs):
            var k = Int(r.next() % 4)
            if k == 0 or k == 3:
                out.append(Command(CMD_LINE_TO, r.point(), Point(0.0, 0.0), Point(0.0, 0.0)))
            elif k == 1:
                var c = r.point()
                out.append(Command(CMD_QUAD_TO, c, r.point(), Point(0.0, 0.0)))
            else:
                var c1 = r.point()
                var c2 = r.point()
                out.append(Command(CMD_CURVE_TO, c1, c2, r.point()))
        if r.next() % 3 != 0:
            out.append(Command(CMD_CLOSE, Point(0.0, 0.0), Point(0.0, 0.0), Point(0.0, 0.0)))
    return out^


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def glyph_section(path: String) raises:
    var font = FontRef(read_file(path), 0)
    var num = Int(font.maxp().num_glyphs)
    var hintings: List[Hinting] = [
        Hinting.None_(), Hinting.TrueType(10.0), Hinting.TrueType(16.0),
        Hinting.Auto(12.0), Hinting.Vertical(16.0), Hinting.Mono(24.0),
    ]
    var skews: List[UInt8] = [0, 12]
    var coords: List[Int16] = []
    for gid in range(num):
        for hi in range(len(hintings)):
            for skew in skews:
                var res = extract(font, coords, UInt16(gid), skew, hintings[hi])
                if res:
                    var built = res.take()
                    print("G", gid, hi, skew, "ok", bits4(built.bbox), len(built.texels),
                          hex_word(fnv(built.texels), 16))
                    if gid % 53 == 0:
                        dump(built.texels)
                else:
                    print("G", gid, hi, skew, "none")


def synth_section() raises:
    for seed in range(1, 3001):
        var cmds = synth(UInt64(seed))
        var lean_choices: List[Float64] = [0.0, 0.25, -0.5]
        var unit_choices: List[Float64] = [1.0, 0.5, 0.125]
        var lean = lean_choices[seed % 3]
        var unit = unit_choices[seed % 2]
        var res = build_into(cmds, unit, lean)
        if res:
            var built = res.take()
            print("S", seed, "ok", bits4(built.bbox), len(built.texels))
            dump(built.texels)
        else:
            print("S", seed, "none")


def bounded_section() raises:
    var budgets: List[PathBudget] = [
        PathBudget.default(),
        PathBudget(4, 40, 512.0 * 512.0, 4096, 0),
        PathBudget(24, 256, 100.0, 4096, 0),
        PathBudget(24, 256, 512.0 * 512.0, 30, 0),
    ]
    var tols: List[Float64] = [0.1, 0.5, 0.01]
    var scales: List[Float32] = [1.0, 0.5, 2.0]
    for seed in range(1, 1501):
        var cmds = synth(UInt64(seed))
        var tol = tols[seed % 3]
        var scale = scales[seed % 3]
        var o = build_bounded_closed(cmds, tol, scale, budgets[seed % 4])
        if o.reason == -1:
            print("B", seed, "ok", bits4(o.built.bbox), o.band_count, o.total_curves,
                  o.max_curves_in_band, o.texel_count)
            dump(o.built.texels)
        else:
            print("B", seed, "err", o.reason)


def main() raises:
    var args = argv()
    var section = String(args[2])
    if section == "glyph":
        glyph_section(String(args[1]))
    elif section == "synth":
        synth_section()
    elif section == "bounded":
        bounded_section()
