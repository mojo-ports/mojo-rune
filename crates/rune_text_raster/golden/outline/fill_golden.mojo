# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints fill_mask and coverage records for diff against the Rust driver's `fill` section.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_text_raster/golden/outline/fill_golden.mojo <font.ttf>"""
from std.memory import bitcast
from std.sys import argv
from std.memory import bitcast
from std.math import floor, ceil
from rune_font.sfnt import FontRef
from rune_paint.atlas import Fill, QueuedFill, COVERAGE_LCD_RGB
from rune_text_raster.outline.mod import Outline, V2, V4, extract
from rune_text_raster.outline.build.mod import Built, Texel
from rune_text_raster.outline.cover import coverage
from rune_text_raster.outline.fill import fill_mask, share_rows, fill_shared
from rune_svg.geom import Command, Point, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE
from rune_shape.shape_diagram import PathBudget
from rune_text_raster.outline.store.mod import OutlineStore, Key, FOUND_OUTLINE
from rune_text_raster.outline.mod import Hinting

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






def fnv_u8(bytes: List[UInt8]) -> UInt64:
    var h: UInt64 = 0xcbf29ce484222325
    for b in bytes:
        h = h ^ UInt64(b)
        h = h * 0x100000001b3
    return h


def hex_byte(b: UInt8) -> String:
    return hex_word(UInt64(b), 2)


def fill_section(path: String) raises:
    var font = FontRef(read_file(path), 0)
    var upem = font.head().units_per_em
    var upem_f = Float32(upem)
    var num = Int(font.maxp().num_glyphs)
    var store = OutlineStore()
    var coords: List[Int16] = []
    var recs: List[Int] = []
    var boxes: List[V4] = []
    for gid in range(num):
        var key = Key(1, 0, UInt32(gid), 0, 0, 0)
        var got = extract(font, coords, UInt16(gid), 0, Hinting.None_())
        var found = store.glyph_from_built(key, got^)
        if found.kind == FOUND_OUTLINE:
            recs.append(Int(found.glyph.record))
            boxes.append(found.glyph.bbox)
        else:
            recs.append(-1)
            boxes.append(V4(0.0))
    var sizes: List[Int] = [9, 13, 17, 24, 36]
    var covs: List[UInt32] = [0, 3, 5]
    var rads: List[Float32] = [0.0, 0.5]
    for gid in range(num):
        if gid % 4 != 0 or recs[gid] < 0:
            continue
        var record = UInt32(recs[gid])
        var bbox = boxes[gid]
        for size in sizes:
            for phase in range(4):
                for cov in covs:
                    for rad in rads:
                        var x = Float32(phase) / 4.0
                        var o = Outline(V2(x, 0.0), Float32(size) / upem_f, 1.0, record, 0, rad, cov)
                        var r = o.rect(bbox)
                        var l = floor(r[0])
                        var t = floor(r[1])
                        var w = Int(ceil(r[0] + r[2]) - l)
                        var h = Int(ceil(r[1] + r[3]) + 1.0 - t)
                        if cov != 0:
                            w *= 3
                        var out: List[UInt8] = []
                        var f = Fill(record, 0, o.scale, rad, V2(x - l, -t), cov)
                        fill_mask(store, f, SIMD[DType.uint32, 2](0, 0), w, h, out)
                        print("F", gid, size, phase, cov, hex_word(UInt64(bitcast[DType.uint32](rad)), 8),
                              Int(l), Int(t), w, h, hex_word(fnv_u8(out), 16))
                        if gid % 40 == 0:
                            for row in range(h):
                                var line = String("")
                                for c in range(w):
                                    line += hex_byte(out[row * w + c])
                                print(line)
    for gid in range(num):
        if gid % 9 != 0 or recs[gid] < 0:
            continue
        var record = UInt32(recs[gid])
        var bbox = boxes[gid]
        for rad in [Float32(0.0), Float32(0.3)]:
            for iy in range(7):
                for ix in range(7):
                    var lx = bbox[0] / upem_f * 0.0 + Float32(ix - 3) * 0.6 * (bbox[2] - bbox[0]) / 12.0
                    var ly = Float32(iy - 3) * 0.6 * (bbox[3] - bbox[1]) / 12.0
                    var c = coverage(store, record, 0, V2(lx, ly), 0.02, rad, 0.5)
                    print("V", gid, hex_word(UInt64(bitcast[DType.uint32](lx)), 8),
                          hex_word(UInt64(bitcast[DType.uint32](ly)), 8), hex_word(UInt64(bitcast[DType.uint32](c)), 8))


def _u32_of(v: Float32) -> Int:
    """`v as u32` for the non-negative sizes used here."""
    if not (v > 0.0):
        return 0
    return Int(v)


def shared_section(path: String) raises:
    var font = FontRef(read_file(path), 0)
    var upem = font.head().units_per_em
    var upem_f = Float32(upem)
    var num = Int(font.maxp().num_glyphs)
    var store = OutlineStore()
    var coords: List[Int16] = []
    var recs: List[Int] = []
    var boxes: List[V4] = []
    for gid in range(num):
        var key = Key(1, 0, UInt32(gid), 0, 0, 0)
        var got = extract(font, coords, UInt16(gid), 0, Hinting.None_())
        var found = store.glyph_from_built(key, got^)
        if found.kind == FOUND_OUTLINE:
            recs.append(Int(found.glyph.record))
            boxes.append(found.glyph.bbox)
        else:
            recs.append(-1)
            boxes.append(V4(0.0))
    var fills: List[QueuedFill] = []
    for gid in range(num):
        if gid % 4 != 0 or recs[gid] < 0:
            continue
        var record = UInt32(recs[gid])
        var bbox = boxes[gid]
        for size in [12, 24]:
            for cov in [UInt32(0), UInt32(5)]:
                for phase in range(4):
                    var x = Float32(phase) / 4.0
                    var o = Outline(V2(x, 0.0), Float32(size) / upem_f, 1.0, record, 0, 0.25, cov)
                    var r = o.rect(bbox)
                    var l = floor(r[0])
                    var t = floor(r[1])
                    var w = max(_u32_of(ceil(r[0] + r[2]) - l), 1)
                    var h = max(_u32_of(ceil(r[1] + r[3]) + 1.0 - t), 1)
                    if cov != 0:
                        w *= 3
                    var rect = SIMD[DType.uint32, 4](UInt32(phase * 4), UInt32(phase % 2), UInt32(w), UInt32(h))
                    fills.append(QueuedFill(rect, Fill(record, 0, o.scale, 0.25, V2(x - l, -t), cov)))
    var groups = share_rows(fills)
    print("groups", len(groups))
    for group in groups:
        var idx = String("G")
        for v in group:
            idx += " " + String(v)
        print(idx)
        var outs: List[List[UInt8]] = []
        for _ in range(len(group)):
            outs.append(List[UInt8]())
        fill_shared(store, fills, group, outs)
        for v in outs:
            print("M", hex_word(fnv_u8(v), 16), len(v))


def main() raises:
    var args = argv()
    if len(args) > 2 and String(args[2]) == "shared":
        shared_section(String(args[1]))
    else:
        fill_section(String(args[1]))
