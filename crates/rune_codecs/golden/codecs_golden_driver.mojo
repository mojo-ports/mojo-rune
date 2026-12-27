# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust golden program for a list of PNG/APNG/GIF files.

Usage: `pixi run mojo build --Werror -I codecs -I deflate codecs/codecs_golden_driver.mojo -o drv`
then `drv dec <list.txt> <dir>`, `drv enc <manifest> <dir>`, or `drv bench <png|pngrgb|gif> <file> <iters>`.
"""

from std.sys import argv
from std.pathlib import Path
from std.time import perf_counter_ns

from rune_codecs.codecs_error import AlphaMode, DecodeLimits
from rune_codecs.codecs_gif_decode import GifVersion, GifDecoder, GifFrameInfo, GifInfo, Repeat, decode_first_frame_rgba8, read_info as gif_read_info
from rune_codecs.codecs_png_apng import ApngDecoder
from rune_codecs.codecs_png_decode import (
    PngRowReader,
    decode_raw,
    decode_rgb8,
    decode_with_alpha,
    read_header,
    read_info,
)
from rune_codecs.codecs_png_encode import EncodeOptions, FilterStrategy, encode_raw
from rune_codecs.codecs_png_stream import PngStreamReader
from rune_codecs.codecs_png_types import (
    BitDepth,
    Chromaticities,
    Cicp,
    ColorType,
    FrameControl,
    PixelDimensions,
    PngHeader,
    PngInfo,
    SrgbIntent,
    Transparency,
    Unit,
)


def fnv(b: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for x in b:
        h ^= UInt64(x)
        h = h * UInt64(0x100000001B3)
    return h


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 15
    while i >= 0:
        var nib = Int((v >> UInt64(i * 4)) & 0xF)
        out += digits[byte = nib]
        i -= 1
    return out


def px(b: List[UInt8]) -> String:
    return "len=" + String(len(b)) + " hash=" + hex16(fnv(b))


def opt_bytes(has: Bool, b: List[UInt8]) -> String:
    if not has:
        return "none"
    return px(b)


def b2i(b: Bool) -> String:
    return "1" if b else "0"


def il_code(h: PngHeader) -> String:
    return "1" if h.interlaced() else "0"


def hdr_s(h: PngHeader) -> String:
    return (
        String(h.width) + "x" + String(h.height) + " bd=" + String(h.bit_depth.bits())
        + " ct=" + String(h.color_type.code()) + " il=" + il_code(h)
    )


def fc_s(f: FrameControl) -> String:
    return (
        String(f.sequence_number) + ":" + String(f.width) + ":" + String(f.height) + ":"
        + String(f.x_offset) + ":" + String(f.y_offset) + ":" + String(f.delay_num) + ":"
        + String(f.delay_den) + ":" + String(f.dispose_op.code()) + ":" + String(f.blend_op.code())
    )


def gfi_s(f: GifFrameInfo) -> String:
    return (
        String(f.left) + "," + String(f.top) + "," + String(f.width) + "," + String(f.height) + ","
        + b2i(f.interlaced) + "," + String(f.delay) + "," + String(f.dispose.code()) + ","
        + String(f.transparent) + "," + b2i(f.has_local_color_table)
    )


def flat_hash(v: List[UInt8]) -> String:
    return String(len(v) // 3) + ":" + hex16(fnv(v))


def rep_s(r: Repeat) -> String:
    match r:
        case Repeat.Finite(n):
            return "F" + String(n)
        case Repeat.Infinite():
            return "inf"


def png_info_s(i: PngInfo) -> String:
    var s = hdr_s(i.header())
    if i.palette:
        s += " pal=" + flat_hash(i.palette.value())
    else:
        s += " pal=none"
    if not i.trns:
        s += " trns=none"
    else:
        match i.trns.value():
            case Transparency.Gray(g):
                s += " trns=g" + String(g)
            case Transparency.Rgb(r, g, b):
                s += " trns=rgb" + String(r) + "," + String(g) + "," + String(b)
            case Transparency.Indexed(a):
                s += " trns=i" + String(len(a)) + ":" + hex16(fnv(a))
    if not i.iccp:
        s += " iccp=none"
    else:
        var name = String()
        for b in i.iccp.value().name:
            name += chr(Int(b))
        s += " iccp=" + name + ":" + px(i.iccp.value().data)
    s += " srgb=" + (String(i.srgb.value().code()) if i.srgb else String("none"))
    if i.cicp:
        var c = i.cicp.value()
        s += " cicp=" + String(c.color_primaries) + ":" + String(c.transfer_characteristics) + ":" + String(c.matrix_coefficients) + ":" + b2i(c.video_full_range)
    else:
        s += " cicp=none"
    s += " gamma=" + (String(i.gamma.value()) if i.gamma else String("none"))
    if i.chrm:
        var c = i.chrm.value()
        s += " chrm=" + String(c.white_x) + ":" + String(c.white_y) + ":" + String(c.red_x) + ":" + String(c.red_y) + ":" + String(c.green_x) + ":" + String(c.green_y) + ":" + String(c.blue_x) + ":" + String(c.blue_y)
    else:
        s += " chrm=none"
    if i.phys:
        var p = i.phys.value()
        s += " phys=" + String(p.x_per_unit) + ":" + String(p.y_per_unit) + ":" + String(p.unit.code())
    else:
        s += " phys=none"
    s += " exif=" + (px(i.exif.value()) if i.exif else String("none"))
    if i.actl:
        s += " actl=" + String(i.actl.value().num_frames) + ":" + String(i.actl.value().num_plays)
    else:
        s += " actl=none"
    if i.default_frame_control:
        s += " dfc=" + fc_s(i.default_frame_control.value())
    else:
        s += " dfc=none"
    return s


@fieldwise_init
struct Lim(Copyable, ImplicitlyCopyable):
    var name: String
    var lim: DecodeLimits


def lim_variants() -> List[Lim]:
    var v = List[Lim]()
    v.append(Lim("def", DecodeLimits.default()))
    v.append(Lim("tight", DecodeLimits(64, 64, 3000, 5000)))
    v.append(Lim("mid", DecodeLimits(4096, 4096, 1 << 22, 40000)))
    v.append(Lim("small", DecodeLimits(4096, 4096, 1 << 22, 1000)))
    return v^


def line(name: String, op: String, r: String):
    print(name + " " + op + " " + r)


def row_buf_len(mode: Int, wd: Int, rb: Int) -> Int:
    if mode < 2:
        return wd * 4
    if mode == 2:
        return wd * 3
    return rb


def png_file(name: String, data: List[UInt8]):
    try:
        line(name, "header", hdr_s(read_header(data)))
    except e:
        line(name, "header", "err " + String(e))
    var lims = lim_variants()
    for li in range(len(lims)):
        var ln = lims[li].name
        var lim = lims[li].lim
        try:
            line(name, "info." + ln, png_info_s(read_info(data, lim)))
        except e:
            line(name, "info." + ln, "err " + String(e))
        for ai in range(2):
            var alpha = AlphaMode.Straight if ai == 0 else AlphaMode.Premultiplied
            var an = "s" if ai == 0 else "p"
            try:
                var d = decode_with_alpha(data, lim, alpha)
                line(name, "rgba" + an + "." + ln, "ok " + px(d.pixels))
            except e:
                line(name, "rgba" + an + "." + ln, "err " + String(e))
        try:
            var d = decode_rgb8(data, lim)
            line(name, "rgb." + ln, "ok " + px(d.pixels))
        except e:
            line(name, "rgb." + ln, "err " + String(e))
        try:
            var d = decode_raw(data, lim)
            line(name, "raw." + ln, "ok " + px(d.pixels))
        except e:
            line(name, "raw." + ln, "err " + String(e))
    for li in range(len(lims)):
        var ln = lims[li].name
        var lim = lims[li].lim
        if ln == "small":
            continue
        for mode in range(4):
            var tag = "rgbas"
            if mode == 1:
                tag = "rgbap"
            elif mode == 2:
                tag = "rgb"
            elif mode == 3:
                tag = "raw"
            # PngRowReader
            try:
                var r = PngRowReader(data, lim)
                var wd = r.info.width
                var rb = r.raw_row_bytes()
                var all = List[UInt8]()
                var buf = List[UInt8](length=row_buf_len(mode, wd, rb), fill=0)
                var n = 0
                var res = String("ok")
                while True:
                    try:
                        var more: Bool
                        if mode == 0:
                            more = r.next_row_rgba8(AlphaMode.Straight, buf)
                        elif mode == 1:
                            more = r.next_row_rgba8(AlphaMode.Premultiplied, buf)
                        elif mode == 2:
                            more = r.next_row_rgb8(buf)
                        else:
                            more = r.next_row_raw(buf)
                        if not more:
                            break
                        all.extend(buf.copy())
                        n += 1
                    except e:
                        res = "err " + String(e)
                        break
                var again: String
                try:
                    var more2: Bool
                    if mode == 0:
                        more2 = r.next_row_rgba8(AlphaMode.Straight, buf)
                    elif mode == 1:
                        more2 = r.next_row_rgba8(AlphaMode.Premultiplied, buf)
                    elif mode == 2:
                        more2 = r.next_row_rgb8(buf)
                    else:
                        more2 = r.next_row_raw(buf)
                    again = "ok:" + ("true" if more2 else "false")
                except e:
                    again = "err:" + String(e)
                line(name, "rowrd." + tag + "." + ln, "rows=" + String(n) + " " + px(all) + " " + res + " again=" + again)
            except e:
                line(name, "rowrd." + tag + "." + ln, "err " + String(e))
            # PngStreamReader
            try:
                var r = PngStreamReader(data.copy(), lim)
                var wd = r.info.width
                var rb = r.raw_row_bytes()
                var all = List[UInt8]()
                var buf = List[UInt8](length=row_buf_len(mode, wd, rb), fill=0)
                var n = 0
                var res = String("ok")
                while True:
                    try:
                        var more: Bool
                        if mode == 0:
                            more = r.next_row_rgba8(AlphaMode.Straight, buf)
                        elif mode == 1:
                            more = r.next_row_rgba8(AlphaMode.Premultiplied, buf)
                        elif mode == 2:
                            more = r.next_row_rgb8(buf)
                        else:
                            more = r.next_row_raw(buf)
                        if not more:
                            break
                        all.extend(buf.copy())
                        n += 1
                    except e:
                        res = "err " + String(e)
                        break
                var again: String
                try:
                    var more2: Bool
                    if mode == 0:
                        more2 = r.next_row_rgba8(AlphaMode.Straight, buf)
                    elif mode == 1:
                        more2 = r.next_row_rgba8(AlphaMode.Premultiplied, buf)
                    elif mode == 2:
                        more2 = r.next_row_rgb8(buf)
                    else:
                        more2 = r.next_row_raw(buf)
                    again = "ok:" + ("true" if more2 else "false")
                except e:
                    again = "err:" + String(e)
                line(name, "strm." + tag + "." + ln, "rows=" + String(n) + " " + px(all) + " " + res + " again=" + again)
            except e:
                line(name, "strm." + tag + "." + ln, "err " + String(e))
    for li in range(len(lims)):
        var ln = lims[li].name
        var lim = lims[li].lim
        if ln == "small":
            continue
        for ai in range(2):
            var alpha = AlphaMode.Straight if ai == 0 else AlphaMode.Premultiplied
            var an = "s" if ai == 0 else "p"
            try:
                var d = ApngDecoder(data.copy(), lim)
                var s = (
                    "actl=" + String(d.animation_control().num_frames) + ":"
                    + String(d.animation_control().num_plays) + " defonly="
                    + b2i(d.has_default_image_only())
                )
                try:
                    var p = d.read_default_image(alpha)
                    s += " def=" + px(p)
                except e:
                    s += " def=err " + String(e)
                while True:
                    try:
                        var f = d.next_frame(alpha)
                        if f:
                            s += " | " + fc_s(f.value().control) + " " + px(f.value().pixels)
                        else:
                            s += " | end"
                            break
                    except e:
                        s += " | err " + String(e)
                        break
                var again: String
                try:
                    var f2 = d.next_frame(alpha)
                    again = "ok:" + ("true" if f2 else "false")
                except e:
                    again = "err:" + String(e)
                s += " | again=" + again + " exif=" + (px(d.info.exif.value()) if d.info.exif else String("none"))
                line(name, "apng" + an + "." + ln, s)
            except e:
                line(name, "apng" + an + "." + ln, "err " + String(e))


def gif_file(name: String, data: List[UInt8]):
    var lims = lim_variants()
    for li in range(len(lims)):
        var ln = lims[li].name
        var lim = lims[li].lim
        try:
            var i = gif_read_info(data, lim)
            var gct = String("none")
            if i.global_color_table:
                gct = flat_hash(i.global_color_table.value())
            line(
                name,
                "ginfo." + ln,
                (String(87) if i.version == GifVersion.Gif87a else String(89)) + " " + String(i.width) + "x" + String(i.height)
                + " gct=" + gct + " bg=" + String(i.background_color_index) + " par="
                + String(i.pixel_aspect_ratio) + " rep=" + rep_s(i.repeat) + " icc="
                + (px(i.icc_profile.value()) if i.icc_profile else String("none")),
            )
        except e:
            line(name, "ginfo." + ln, "err " + String(e))
        try:
            var t = decode_first_frame_rgba8(data, lim)
            line(name, "gfirst." + ln, gfi_s(t[1].info) + " " + px(t[1].pixels))
        except e:
            line(name, "gfirst." + ln, "err " + String(e))
        try:
            var d = GifDecoder(data.copy(), lim)
            var s = String()
            var buf = List[UInt8]()
            while True:
                try:
                    var fi = d.next_frame_into(buf)
                    if fi:
                        s += gfi_s(fi.value()) + " " + px(buf) + " | "
                    else:
                        s += "end"
                        break
                except e:
                    s += "err " + String(e)
                    break
            var again: String
            try:
                var f2 = d.next_frame()
                again = "ok:" + ("true" if f2 else "false")
            except e:
                again = "err:" + String(e)
            s += " | again=" + again + " repeat=" + rep_s(d.info.repeat)
            line(name, "gdec." + ln, s)
        except e:
            line(name, "gdec." + ln, "err " + String(e))


def parse_filter(s: String) -> FilterStrategy:
    if s == "adaptive":
        return FilterStrategy.Adaptive
    if s == "none":
        return FilterStrategy.None_
    if s == "sub":
        return FilterStrategy.Sub
    if s == "up":
        return FilterStrategy.Up
    if s == "avg":
        return FilterStrategy.Average
    return FilterStrategy.Paeth


def split_ws(s: String) -> List[String]:
    var out = List[String]()
    for p in s.split(" "):
        if p.byte_length() > 0:
            out.append(String(p))
    return out^


def read_opt(path: String) -> Optional[List[UInt8]]:
    try:
        return Optional[List[UInt8]](Path(path).read_bytes())
    except:
        return None


def enc_case(dir: String, text: String) raises:
    var f = split_ws(text)
    var name = f[0]
    var w = atol(f[1])
    var h = atol(f[2])
    var ct = ColorType.from_byte(UInt8(atol(f[3]))).value()
    var bd = BitDepth.from_byte(UInt8(atol(f[4]))).value()
    var opts = EncodeOptions()
    opts.compression = atol(f[5])
    opts.filter = parse_filter(f[6])
    var flags = f[7]
    var raw = Path(dir + "/" + name + ".raw").read_bytes()
    var pal = read_opt(dir + "/" + name + ".pal")
    var trns = read_opt(dir + "/" + name + ".trns")
    var icc = read_opt(dir + "/" + name + ".icc")
    var exif = read_opt(dir + "/" + name + ".exif")
    var icc_name = String()
    var has_icc = False
    for fl in flags.split(","):
        var kv = String(fl)
        var key = kv
        var val = String()
        var eq = kv.find("=")
        if eq:
            key = String(kv[byte=0 : eq.value()])
            val = String(kv[byte = eq.value() + 1 :])
        if key == "srgb":
            if val == "0":
                opts.srgb = Optional[SrgbIntent](SrgbIntent.Perceptual)
            elif val == "1":
                opts.srgb = Optional[SrgbIntent](SrgbIntent.RelativeColorimetric)
            elif val == "2":
                opts.srgb = Optional[SrgbIntent](SrgbIntent.Saturation)
            else:
                opts.srgb = Optional[SrgbIntent](SrgbIntent.AbsoluteColorimetric)
        elif key == "gamma":
            opts.gamma = Optional[Int](atol(val))
        elif key == "chrm":
            var n = List[Int]()
            for x in val.split(":"):
                n.append(atol(String(x)))
            opts.chrm = Optional[Chromaticities](Chromaticities(n[0], n[1], n[2], n[3], n[4], n[5], n[6], n[7]))
        elif key == "phys":
            var n = List[Int]()
            for x in val.split(":"):
                n.append(atol(String(x)))
            opts.phys = Optional[PixelDimensions](PixelDimensions(n[0], n[1], Unit.Meter if n[2] == 1 else Unit.Unspecified))
        elif key == "cicp":
            var n = List[Int]()
            for x in val.split(":"):
                n.append(atol(String(x)))
            opts.cicp = Optional[Cicp](Cicp(n[0], n[1], n[2], n[3] == 1))
        elif key == "icc":
            icc_name = val.replace("_", " ")
            has_icc = True
    if has_icc:
        opts.iccp_name = Optional[String](icc_name)
        if icc:
            opts.iccp_data = icc.value().copy()
    if Bool(flags.find("exif")):
        opts.exif = exif.copy() if exif else Optional[List[UInt8]](List[UInt8]())
    try:
        var b = encode_raw(w, h, ct, bd, raw, pal, trns, opts)
        print(name + " enc ok " + px(b))
    except e:
        print(name + " enc err " + String(e))


def main() raises:
    var args = argv()
    var mode = String(args[1])
    if mode == "dec":
        var names = Path(String(args[2])).read_text().split("\n")
        var dir = String(args[3])
        for name in names:
            if name.byte_length() == 0:
                continue
            var data = Path(dir + "/" + String(name)).read_bytes()
            if String(name).endswith(".gif"):
                gif_file(String(name), data)
            else:
                png_file(String(name), data)
    elif mode == "enc":
        var lines = Path(String(args[2])).read_text().split("\n")
        var dir = String(args[3])
        for ln in lines:
            if String(ln).strip().byte_length() == 0:
                continue
            enc_case(dir, String(ln))
    elif mode == "bench":
        var kind = String(args[2])
        var data = Path(String(args[3])).read_bytes()
        var iters = atol(String(args[4]))
        var t0 = perf_counter_ns()
        var acc = 0
        for _ in range(iters):
            if kind == "png":
                acc += len(decode_with_alpha(data, DecodeLimits.default(), AlphaMode.Straight).pixels)
            elif kind == "pngrgb":
                acc += len(decode_rgb8(data, DecodeLimits.default()).pixels)
            else:
                var d = GifDecoder(data.copy(), DecodeLimits.default())
                var buf = List[UInt8]()
                while True:
                    var fi = d.next_frame_into(buf)
                    if not fi:
                        break
                    acc += len(buf)
        var el = Float64(perf_counter_ns() - t0) / 1.0e6
        print("mojo " + String(el / Float64(iters)) + " ms/iter (acc " + String(acc) + ")")
    elif mode == "benchenc":
        var raw = Path(String(args[2])).read_bytes()
        var w = atol(String(args[3]))
        var h = atol(String(args[4]))
        var ct = ColorType.from_byte(UInt8(atol(String(args[5])))).value()
        var bd = BitDepth.from_byte(UInt8(atol(String(args[6])))).value()
        var opts = EncodeOptions()
        opts.compression = atol(String(args[7]))
        opts.filter = parse_filter(String(args[8]))
        var iters = atol(String(args[9]))
        var t0 = perf_counter_ns()
        var acc = 0
        for _ in range(iters):
            acc += len(encode_raw(w, h, ct, bd, raw, None, None, opts))
        var el = Float64(perf_counter_ns() - t0) / 1.0e6
        print("mojo " + String(el / Float64(iters)) + " ms/iter (acc " + String(acc) + ")")
