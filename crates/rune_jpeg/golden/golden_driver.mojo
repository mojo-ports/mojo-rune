# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as the Rust golden program for a list of JPEG files.

Usage: `pixi run mojo run --Werror -I jpeg jpeg/golden_driver.mojo <list.txt> <dir>`
"""

from std.sys import argv
from std.pathlib import Path

from rune_jpeg.color import OutputFormat, UpsampleFilter
from rune_jpeg.decode import DecodeOptions, DecodedJpeg, decode, decode_info, decode_rgb8_rows
from rune_jpeg.error import DecodeLimits
from rune_jpeg.info import JpegInfo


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


def pix(
    data: List[UInt8], options: DecodeOptions, format: OutputFormat, dst_len: Int = -1
) -> String:
    try:
        var d = decode(data, options, format, True, dst_len)
        return (
            "ok len="
            + String(len(d.pixels))
            + " hash="
            + hex16(fnv(d.pixels))
            + " cs="
            + d.info.color_space.debug()
        )
    except e:
        return "err " + String(e)


def opt_hash(has: Bool, v: List[UInt8]) -> String:
    if not has:
        return "none"
    return String(len(v)) + ":" + hex16(fnv(v))


def info_line(i: JpegInfo) -> String:
    var s = String("info ")
    s += String(i.width) + "x" + String(i.height)
    s += " p=" + String(i.precision) + " nc=" + String(i.num_components)
    s += " cs=" + i.color_space.debug() + " enc=" + i.encoding.debug() + " comps=["
    for k in range(i.num_components):
        if k > 0:
            s += ", "
        var c = i.components[k]
        s += (
            "ComponentInfo { id: "
            + String(c.id)
            + ", h_samp: "
            + String(c.h_samp)
            + ", v_samp: "
            + String(c.v_samp)
            + ", quant_table: "
            + String(c.quant_table)
            + " }"
        )
    s += "] rst=" + String(i.restart_interval) + " jfif="
    if i.has_jfif:
        s += (
            "Some(JfifInfo { version_major: "
            + String(i.jfif.version_major)
            + ", version_minor: "
            + String(i.jfif.version_minor)
            + ", units: "
            + i.jfif.units.debug()
            + ", x_density: "
            + String(i.jfif.x_density)
            + ", y_density: "
            + String(i.jfif.y_density)
            + " })"
        )
    else:
        s += "None"
    s += " adobe="
    if i.has_adobe:
        s += "Some(" + i.adobe_transform.debug() + ")"
    else:
        s += "None"
    s += " exif=" + opt_hash(i.has_exif, i.exif)
    s += " icc=" + opt_hash(i.has_icc, i.icc_profile)
    return s


def main() raises:
    var args = argv()
    var names = Path(String(args[1])).read_text().split("\n")
    var dir = String(args[2])
    var lim = DecodeLimits.default()
    var dflt = DecodeOptions.new(lim)
    var near = DecodeOptions(lim, UpsampleFilter.Nearest)
    for name in names:
        if name.byte_length() == 0:
            continue
        var data = Path(dir + "/" + String(name)).read_bytes()
        print("== " + String(name))
        var info_ok = False
        var rgb_len = -1
        try:
            var i = decode_info(data, lim)
            print(info_line(i))
            info_ok = True
            rgb_len = i.width * i.height * 3
        except e:
            print("info err " + String(e))
        print("rgba " + pix(data, dflt, OutputFormat.Rgba8))
        print("rgb_nearest " + pix(data, near, OutputFormat.Rgb8))
        print("rgba_nearest " + pix(data, near, OutputFormat.Rgba8))
        print("raw " + pix(data, dflt, OutputFormat.Raw))
        print("raw_nearest " + pix(data, near, OutputFormat.Raw))
        print("rgb_lim " + pix(data, DecodeOptions.new(DecodeLimits.new(70, 70, 3000, 1500)), OutputFormat.Rgb8))
        print(
            "rgb_lim2 "
            + pix(
                data,
                DecodeOptions.new(DecodeLimits.new(65535, 65535, 1 << 26, 2500).with_max_scans(1)),
                OutputFormat.Rgb8,
            )
        )
        print("rgb_scans0 " + pix(data, DecodeOptions.new(lim.with_max_scans(0)), OutputFormat.Rgb8))
        var hh = 0
        if info_ok:
            hh = decode_info(data, lim).height
        var fails: List[Int] = [-1, 0, 3, hh // 2, max(hh - 1, 0)]
        for fail in fails:
            var rr = decode_rgb8_rows(data, lim, fail)
            var hsh = fnv(rr.rows)
            var res = String("ok cs=") + rr.info.color_space.debug()
            if rr.has_err:
                res = "err " + rr.err
            print("rows fail=" + String(fail) + " n=" + String(rr.nrows) + " hash=" + hex16(hsh) + " " + res)
        try:
            _ = decode(data, dflt, OutputFormat.Rgba8, True, 5)
            print("into_bad ok")
        except e:
            print("into_bad err " + String(e))
        if info_ok and rgb_len < 20000000:
            try:
                var d = decode(data, dflt, OutputFormat.Rgb8, False, rgb_len)
                print(
                    "into_ok hash="
                    + hex16(fnv(d.pixels))
                    + " cs="
                    + d.info.color_space.debug()
                    + " exif="
                    + ("true" if d.info.has_exif else "false")
                    + " icc="
                    + ("true" if d.info.has_icc else "false")
                )
            except e:
                print("into_ok err " + String(e))
