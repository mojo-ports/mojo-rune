# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/build.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints outline store records for diff against the Rust driver's `store` section.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_text_raster/golden/outline/store_golden.mojo"""
from std.memory import bitcast
from std.sys import argv
from std.memory import bitcast
from rune_paint.atlas import OutlineBacking
from rune_svg.geom import Command, Point, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE
from rune_shape.shape_diagram import PathBudget
from rune_text_raster.outline.build.mod import Built, Texel, build_into
from rune_text_raster.outline.store.mod import OutlineStore, Key, FOUND_OUTLINE, FOUND_EMPTY, FOUND_FULL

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




def fnv_bytes_of(texels: List[Texel]) -> UInt64:
    return fnv(texels)


def fnv_u8(bytes: List[UInt8]) -> UInt64:
    var h: UInt64 = 0xcbf29ce484222325
    for b in bytes:
        h = h ^ UInt64(b)
        h = h * 0x100000001b3
    return h


def texel_bytes(texels: List[Texel]) -> List[UInt8]:
    var out: List[UInt8] = []
    for t in texels:
        for lane in range(4):
            var w = t[lane]
            for b in range(4):
                out.append(UInt8((w >> UInt32(8 * b)) & 0xFF))
    return out^


def rect_texels(texels: List[Texel]) -> List[UInt8]:
    return texel_bytes(texels)


def store_section() raises:
    var st = OutlineStore()
    var r = Lcg(12345)
    for step in range(4000):
        var op = Int(r.next() % 12)
        if op <= 3:
            var key = Key(r.next() % 3, 0, UInt32(r.next() % 40), 0, 0, 0)
            var seed = r.next() % 500 + 1
            var cmds = synth(seed)
            var got = build_into(cmds, 1.0, 0.0)
            if got:
                var built = got.take()
                built.upem = 1000.0
                var found = st.glyph_from_built(key, Optional[Built](built^))
                if found.kind == FOUND_OUTLINE:
                    print("I O", found.glyph.record, bits4(found.glyph.bbox), bitcast[DType.uint32](found.glyph.upem))
                elif found.kind == FOUND_EMPTY:
                    print("I E")
                else:
                    print("I F")
            else:
                var found = st.glyph_from_built(key, Optional[Built]())
                if found.kind == FOUND_EMPTY:
                    print("I E")
                else:
                    print("I F")
        elif op == 4:
            var key = Key(r.next() % 3, 0, UInt32(r.next() % 40), 0, 0, 0)
            st.record_empty(key)
            print("R")
        elif op == 5:
            var values = SIMD[DType.float64, 16](0.0)
            for i in range(11):
                values[i] = Float64(r.next() % 7) * 0.5
            print("H", st.hint(values))
        elif op == 6:
            var pinned = r.next() % 2 == 0
            print("F", st.begin_frame(pinned))
        elif op == 7:
            var b = OutlineBacking.Gpu if r.next() % 2 == 0 else OutlineBacking.Cpu
            print("B", st.set_backing(b))
        elif op == 8:
            var rects = st.drain_dirty_rects()
            for rc in rects:
                print("D", rc.x, rc.y, rc.width, rc.height, hex_word(fnv_u8(texel_bytes(rc.texels)), 16))
        elif op == 9:
            var got = st.take_dirty()
            if got:
                var pair = got.take()
                print("T", pair[0], hex_word(fnv_u8(texel_bytes(pair[1])), 16))
            else:
                print("T none")
        elif op == 10:
            print("V", st.invalidate())
        else:
            if r.next() % 4 == 0:
                var rows = UInt32(r.next() % 8 + 1)
                st.limit_rows(rows)
                print("L", rows)
            else:
                st.trim_unused()
                print("U")
        if step % 97 == 0:
            st.release()
            print("X")
        elif step % 131 == 0:
            st.release_keeping_backing()
            print("K")
        var rec = UInt32(r.next() % UInt64(st.used + 3))
        var hint = UInt32(0) if r.next() % 2 == 0 else UInt32(r.next() % UInt64(st.used + 3))
        print("C", st.has_cpu_record(rec, hint))
        var digest = String("-")
        if st.texel_base == 0:
            digest = hex_word(fnv_u8(texel_bytes(st.used_texels())), 16)
        print("S used", st.used, "base", st.texel_base, "glyphs", len(st.glyphs), "empty", st.empty_glyphs,
              "full", st.full, "gen", st.generation, "rows", st.rows(), "dirty", st.has_dirty_texels(),
              "digest", digest)


def main() raises:
    store_section()
