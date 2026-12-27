# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr (golden driver for step 65)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints decode/encode results in the same text format as the Rust scratch crate.

Usage: mojo run -I crates -I port crates/rune_exr/golden/exr_golden.mojo <files_dir> [enc|dump]
"""

from std.sys import argv
from rune_exr.exr_decode import (
    decode_info,
    decode_rgba_f32,
    decode_rgba_f16,
    decode_display_f32,
    decode_rgba_f32_with_scratch,
    decode_rgba_f16_with_scratch,
)
from rune_exr.exr_compress import DecodeScratch
from rune_exr.exr_error import ExrLimits
from rune_exr.exr_types import Box2i, Chromaticities, Compression, ExrInfo, LineOrder
from rune_exr.exr_encode import (
    EncodeOptions,
    encode_rgba_f32,
    encode_rgba_f16,
    encode_rgba_f32_with_options,
    encode_rgba_f16_with_options,
    encode_rgb_f32_with_options,
    encode_rgb_f16_with_options,
    encode_gray_f32_with_options,
    encode_gray_f16_with_options,
)
from rune_exr.exr_header import is_exr
from rune_exr.exr_f16 import f32_to_bits, f32_from_bits

comptime FNV_OFFSET: UInt64 = 0xCBF29CE484222325
comptime FNV_PRIME: UInt64 = 0x100000001B3


def lcg(mut seed: UInt64) -> UInt64:
    seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
    return seed


def hex_str(v: UInt64, width: Int) -> String:
    var digits = "0123456789abcdef"
    var db = digits.as_bytes()
    var chars = List[UInt8]()
    var x = v
    for _ in range(width):
        chars.append(db[Int(x & 15)])
        x = x >> 4
    var s = String()
    for i in range(width - 1, -1, -1):
        s += chr(Int(chars[i]))
    return s


def hash_bytes(b: List[UInt8]) -> UInt64:
    var h = FNV_OFFSET
    for i in range(len(b)):
        h = (h ^ UInt64(b[i])) * FNV_PRIME
    return h


def hash_str(s: String) -> UInt64:
    var h = FNV_OFFSET
    var b = s.as_bytes()
    for i in range(len(b)):
        h = (h ^ UInt64(b[i])) * FNV_PRIME
    return h


def hash_f32(v: List[Float32]) -> UInt64:
    var h = FNV_OFFSET
    for i in range(len(v)):
        var u = f32_to_bits(v[i])
        for k in range(4):
            h = (h ^ UInt64((u >> UInt32(8 * k)) & 0xFF)) * FNV_PRIME
    return h


def hash_u16(v: List[UInt16]) -> UInt64:
    var h = FNV_OFFSET
    for i in range(len(v)):
        var u = Int(v[i])
        h = (h ^ UInt64(u & 0xFF)) * FNV_PRIME
        h = (h ^ UInt64(u >> 8)) * FNV_PRIME
    return h


def fmt_info(i: ExrInfo) -> String:
    var s = String("v") + String(i.version) + " ln" + String(1 if i.has_long_names else 0)
    s += " comp" + String(i.compression.to_byte())
    var d = i.data_window
    s += " dw(" + String(d.x_min) + "," + String(d.y_min) + "," + String(d.x_max) + "," + String(d.y_max) + ")"
    var p = i.display_window
    s += " disp(" + String(p.x_min) + "," + String(p.y_min) + "," + String(p.x_max) + "," + String(p.y_max) + ")"
    s += " lo" + String(i.line_order.to_byte())
    s += " par" + hex_str(UInt64(f32_to_bits(i.pixel_aspect_ratio)), 8)
    s += " swc(" + hex_str(UInt64(f32_to_bits(i.screen_window_center_x)), 8) + "," + hex_str(UInt64(f32_to_bits(i.screen_window_center_y)), 8) + ")"
    s += " sww" + hex_str(UInt64(f32_to_bits(i.screen_window_width)), 8)
    s += " ch["
    for k in range(len(i.channels)):
        var c = i.channels[k].copy()
        s += c.name + ":" + String(c.pixel_type.to_i32()) + ":" + String(1 if c.p_linear else 0) + ":" + String(c.x_sampling) + ":" + String(c.y_sampling) + ","
    s += "]"
    if i.has_chromaticities:
        var c = i.chromaticities
        s += " chr[" + hex_str(UInt64(f32_to_bits(c.red_x)), 8) + "," + hex_str(UInt64(f32_to_bits(c.red_y)), 8) + ","
        s += hex_str(UInt64(f32_to_bits(c.green_x)), 8) + "," + hex_str(UInt64(f32_to_bits(c.green_y)), 8) + ","
        s += hex_str(UInt64(f32_to_bits(c.blue_x)), 8) + "," + hex_str(UInt64(f32_to_bits(c.blue_y)), 8) + ","
        s += hex_str(UInt64(f32_to_bits(c.white_x)), 8) + "," + hex_str(UInt64(f32_to_bits(c.white_y)), 8) + "]"
    if i.has_adopted_neutral:
        s += " an[" + hex_str(UInt64(f32_to_bits(i.adopted_neutral_x)), 8) + "," + hex_str(UInt64(f32_to_bits(i.adopted_neutral_y)), 8) + "]"
    if i.has_white_luminance:
        s += " wl" + hex_str(UInt64(f32_to_bits(i.white_luminance)), 8)
    s += " w" + String(i.width()) + " h" + String(i.height()) + " dwid" + String(i.display_width()) + " dh" + String(i.display_height())
    s += " rgb" + String(1 if i.has_rgb() else 0) + " a" + String(1 if i.has_alpha() else 0) + " y" + String(1 if i.has_y() else 0)
    return s


def describe(bytes: List[UInt8], lim: ExrLimits, full: Bool) -> String:
    var s = String("exr") + String(1 if is_exr(bytes) else 0) + " "
    try:
        var i = decode_info(bytes, lim)
        s += "INFO " + fmt_info(i) + " "
    except e:
        s += "INFO ERR:" + String(e) + " "
    try:
        var d = decode_rgba_f32(bytes, lim)
        s += "F32 " + String(d.width) + "x" + String(d.height) + " " + hex_str(hash_f32(d.pixels), 16) + " "
    except e:
        s += "F32 ERR:" + String(e) + " "
    if full:
        try:
            var d = decode_rgba_f16(bytes, lim)
            s += "F16 " + String(d.width) + "x" + String(d.height) + " " + hex_str(hash_u16(d.pixels), 16) + " "
        except e:
            s += "F16 ERR:" + String(e) + " "
    try:
        var d = decode_display_f32(bytes, lim)
        s += "DISP " + String(d.width) + "x" + String(d.height) + " a" + String(1 if d.has_alpha else 0) + " " + hex_str(hash_f32(d.pixels), 16)
    except e:
        s += "DISP ERR:" + String(e)
    return s


def gen_bits32(seed: UInt64, n: Int) -> List[Float32]:
    var st = seed
    var prev = UInt32(0)
    var out = List[Float32](capacity=n)
    for i in range(n):
        var r = lcg(st)
        var k = Int((r >> 60) & 7)
        var v: UInt32
        if k <= 2:
            v = f32_to_bits(Float32(i % 97) / Float32(64.0))
        elif k == 3:
            v = f32_to_bits(Float32(Int((r >> 24) & 0x3FF)) * Float32(0.5))
        elif k == 4:
            v = 0
        elif k == 5:
            v = UInt32((r >> 16) & 0xFFFFFFFF)
        elif k == 6:
            v = f32_to_bits(Float32(Int((r >> 24) & 0xFFFF)) / Float32(1024.0)) | 0x80000000
        else:
            v = prev
        prev = v
        out.append(f32_from_bits(v))
    return out^


def gen_bits16(seed: UInt64, n: Int) -> List[UInt16]:
    var st = seed
    var prev = 0
    var out = List[UInt16](capacity=n)
    for i in range(n):
        var r = lcg(st)
        var k = Int((r >> 60) & 7)
        var v: Int
        if k <= 2:
            v = 0x3000 + (i % 97) * 4
        elif k == 3:
            v = Int((r >> 24) & 0xFFFF)
        elif k == 4:
            v = 0
        elif k == 5:
            v = Int((r >> 16) & 0xFFFF)
        elif k == 6:
            v = 0xBC00 + Int((r >> 30) & 0xFF)
        else:
            v = prev
        prev = v
        out.append(UInt16(v))
    return out^


def mutate(base: List[UInt8], seed: UInt64, idx: Int) -> List[UInt8]:
    var st = seed + UInt64(idx) * UInt64(7919)
    var v = base.copy()
    var r = lcg(st)
    var m = Int((r >> 61) & 3)
    if m == 0:
        var n = Int(lcg(st) >> 20) % (len(v) + 1)
        v.shrink(n)
    elif m == 1:
        var k = 1 + (Int(lcg(st) >> 40) % 3)
        for _ in range(k):
            var p = Int(lcg(st) >> 20) % len(v)
            var sh = Int((lcg(st) >> 40) & 7)
            v[p] = v[p] ^ (UInt8(1) << UInt8(sh))
    elif m == 2:
        var denom = max(max(len(v) - 4, 0), 1)
        var p = Int(lcg(st) >> 20) % denom
        var vals: List[Int] = [0, 1, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 255, 256, 65536, 31]
        var val = vals[Int(lcg(st) >> 40) % 9]
        for i in range(4):
            if p + i < len(v):
                v[p + i] = UInt8((val >> (8 * i)) & 0xFF)
    else:
        var lim = min(len(v), 400)
        var p = Int(lcg(st) >> 20) % lim
        v[p] = UInt8((lcg(st) >> 33) & 0xFF)
    return v^


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def split_lines(s: String) -> List[String]:
    var out = List[String]()
    for part in s.split("\n"):
        if part.byte_length() > 0:
            out.append(String(part))
    return out^


def comp_of(i: Int) -> Compression:
    if i == 0:
        return Compression.Uncompressed
    if i == 1:
        return Compression.Rle
    if i == 2:
        return Compression.Zips
    return Compression.Zip


def enc_line(name: String, b: List[UInt8]) -> String:
    return "ENC " + name + " len" + String(len(b)) + " " + hex_str(hash_bytes(b), 16)


def enc_main() raises:
    var dims: List[Tuple[Int, Int]] = [(1, 1), (2, 3), (5, 17), (16, 16), (33, 40), (64, 1), (1, 70), (100, 33)]
    for di in range(len(dims)):
        var w = dims[di][0]
        var h = dims[di][1]
        for ci in range(4):
            var comp = comp_of(ci)
            for fmt in range(6):
                var seed = UInt64(w * 1000 + h * 10 + ci * 3 + fmt)
                var opts = EncodeOptions()
                opts.compression = comp
                var bytes: List[UInt8]
                var tag: String
                if fmt == 0:
                    bytes = encode_rgba_f32_with_options(w, h, gen_bits32(seed, w * h * 4), opts)
                    tag = "rgba32"
                elif fmt == 1:
                    bytes = encode_rgba_f16_with_options(w, h, gen_bits16(seed, w * h * 4), opts)
                    tag = "rgba16"
                elif fmt == 2:
                    bytes = encode_rgb_f32_with_options(w, h, gen_bits32(seed, w * h * 3), opts)
                    tag = "rgb32"
                elif fmt == 3:
                    bytes = encode_rgb_f16_with_options(w, h, gen_bits16(seed, w * h * 3), opts)
                    tag = "rgb16"
                elif fmt == 4:
                    bytes = encode_gray_f32_with_options(w, h, gen_bits32(seed, w * h), opts)
                    tag = "gray32"
                else:
                    bytes = encode_gray_f16_with_options(w, h, gen_bits16(seed, w * h), opts)
                    tag = "gray16"
                var name = "enc_" + String(w) + "x" + String(h) + "_c" + String(comp.to_byte()) + "_" + tag + ".exr"
                print(enc_line(name, bytes))
    var w = 33
    var h = 40
    for ci in range(4):
        var comp = comp_of(ci)
        var levels: List[Int] = [0, 1, 9]
        for li in range(3):
            var opts = EncodeOptions()
            opts.compression = comp
            opts.zlib_level = levels[li]
            var b = encode_rgba_f32_with_options(w, h, gen_bits32(7, w * h * 4), opts)
            print(enc_line("encopt_c" + String(comp.to_byte()) + "_lvl" + String(levels[li]) + ".exr", b))
        for vi in range(5):
            var opts = EncodeOptions()
            opts.compression = comp
            var tag: String
            if vi == 0:
                opts.line_order = LineOrder.DecreasingY
                tag = "dec"
            elif vi == 1:
                opts.data_window_origin_x = -5
                opts.data_window_origin_y = 7
                tag = "org"
            elif vi == 2:
                opts.data_window_origin_x = 3
                opts.data_window_origin_y = 2
                opts.has_display_window = True
                opts.display_window = Box2i(0, 0, 40, 30)
                tag = "disp1"
            elif vi == 3:
                opts.data_window_origin_x = -10
                opts.data_window_origin_y = -10
                opts.has_display_window = True
                opts.display_window = Box2i(-2, -3, 20, 25)
                tag = "disp2"
            else:
                opts.pixel_aspect_ratio = 2.0
                opts.screen_window_center_x = 0.5
                opts.screen_window_center_y = -1.5
                opts.screen_window_width = 3.25
                opts.has_chromaticities = True
                opts.chromaticities = Chromaticities.rec709()
                opts.has_adopted_neutral = True
                opts.adopted_neutral_x = 0.3127
                opts.adopted_neutral_y = 0.329
                opts.has_white_luminance = True
                opts.white_luminance = 100.0
                tag = "meta"
            var b = encode_rgba_f16_with_options(w, h, gen_bits16(9, w * h * 4), opts)
            print(enc_line("encvar_c" + String(comp.to_byte()) + "_" + tag + ".exr", b))
    # encode errors
    var px = gen_bits32(1, 64)
    for k in range(9):
        var o = EncodeOptions()
        var tag: String
        if k == 0:
            o.compression = Compression.Piz
            tag = "pzcomp"
        elif k == 1:
            o.line_order = LineOrder.RandomY
            tag = "random"
        elif k == 2:
            o.pixel_aspect_ratio = 0.0
            tag = "par0"
        elif k == 3:
            o.pixel_aspect_ratio = f32_from_bits(0x7FC00000)
            tag = "parnan"
        elif k == 4:
            o.screen_window_center_x = f32_from_bits(0x7F800000)
            tag = "swcinf"
        elif k == 5:
            o.screen_window_width = -1.0
            tag = "swwneg"
        elif k == 6:
            o.has_white_luminance = True
            o.white_luminance = f32_from_bits(0x7FC00000)
            tag = "wlnan"
        elif k == 7:
            o.has_display_window = True
            o.display_window = Box2i(5, 5, 1, 1)
            tag = "dispbad"
        else:
            o.data_window_origin_x = 2147483647
            tag = "orgmax"
        try:
            var b = encode_rgba_f32_with_options(4, 4, px, o)
            print("ENCERR " + tag + " OK " + String(len(b)))
        except e:
            print("ENCERR " + tag + " " + String(e))
    try:
        _ = encode_rgba_f32(4, 4, gen_bits32(1, 63), Compression.Zip)
        print("ENCERR len OK")
    except e:
        print("ENCERR len " + String(e))
    try:
        _ = encode_rgba_f16(0, 4, List[UInt16](), Compression.Zip)
        print("ENCERR zero OK")
    except e:
        print("ENCERR zero " + String(e))


def starts_with(s: String, p: String) -> Bool:
    return s.startswith(p)


def dump_main(dir: String) raises:
    var idx = split_lines(read_file_text(dir + "/index.txt"))
    var lim = ExrLimits.default()
    var tight = ExrLimits(20, 20, 300, 4000, 5, 2 * 1024 * 1024)
    var hdr = ExrLimits(16384, 16384, 1 << 26, 1 << 28, 256, 150)
    for ni in range(len(idx)):
        var name = idx[ni]
        var b = read_file(dir + "/" + name)
        print("FILE " + name + " " + describe(b, lim, True))
        print("LIM " + name + " " + describe(b, tight, False))
        print("HDR " + name + " " + describe(b, hdr, False))
        print("UNL " + name + " " + describe(b, ExrLimits.unlimited(), False))
        var sc = DecodeScratch()
        var a: String
        var c: String
        try:
            var d = decode_rgba_f32_with_scratch(b, lim, sc)
            a = hex_str(hash_f32(d.pixels), 16)
        except e:
            a = String(e)
        try:
            var d = decode_rgba_f16_with_scratch(b, lim, sc)
            c = hex_str(hash_u16(d.pixels), 16)
        except e:
            c = String(e)
        print("SCR " + name + " " + a + " " + c)
    var picks = List[String]()
    for ni in range(len(idx)):
        var n = idx[ni]
        if (
            (n.startswith("enc_33x40_c") and "rgba32" in n)
            or (n.startswith("enc_5x17_c") and "rgb16" in n)
            or n.startswith("piz_")
            or n.startswith("tiled_37")
            or n.startswith("tiled_mix")
            or n.startswith("mp_tiled_17x9_8x4_c3")
            or n.startswith("raw_mix_")
            or n == "raw_longname_attrs.exr"
            or n == "raw_rgbh_c1.exr"
            or n == "enc_1x1_c3_gray16.exr"
        ):
            picks.append(n)
    print("PICKS " + String(len(picks)))
    for pi in range(len(picks)):
        var name = picks[pi]
        var b = read_file(dir + "/" + name)
        var count = 400 if len(b) < 3000 else 150
        var seed = UInt64(0xE5E5) + hash_str(name)
        for i in range(count):
            var m = mutate(b, seed, i)
            print("MUT " + name + " " + String(i) + " len" + String(len(m)) + " " + describe(m, lim, False))


def read_file_text(path: String) raises -> String:
    with open(path, "r") as f:
        return f.read()


def main() raises:
    var args = argv()
    var mode = String(args[2]) if len(args) > 2 else String("dump")
    if mode == "enc":
        enc_main()
    else:
        dump_main(String(args[1]))
