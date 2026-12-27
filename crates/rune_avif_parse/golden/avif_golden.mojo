# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-avif-parse (golden driver for step 65)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints `read_avif_with_limits` results in the same text format as the Rust scratch crate.

Usage: mojo run -I crates -I port crates/rune_avif_parse/golden/avif_golden.mojo <files_dir>
"""

from std.sys import argv
from rune_avif_parse.avif_error import ParseLimits
from rune_avif_parse.avif_reader import fourcc_display
from rune_avif_parse.avif_parse import (
    AvifData,
    GridImage,
    ColorKind,
    TransformKind,
    read_avif_with_limits,
)

comptime FNV_OFFSET: UInt64 = 0xCBF29CE484222325
comptime FNV_PRIME: UInt64 = 0x100000001B3


def lcg(mut seed: UInt64) -> UInt64:
    seed = seed * UInt64(6364136223846793005) + UInt64(1442695040888963407)
    return seed


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var db = digits.as_bytes()
    var s = String()
    for i in range(15, -1, -1):
        s += chr(Int(db[Int((v >> UInt64(4 * i)) & 15)]))
    return s


def hash_list(b: List[UInt8]) -> UInt64:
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


def hb(b: List[UInt8]) -> String:
    return String(len(b)) + ":" + hex16(hash_list(b))


def rust_debug_str(s: String) -> String:
    """Rust `{:?}` of a String: quotes, with `\\` and `"` escaped."""
    var out = String('"')
    var b = s.as_bytes()
    for i in range(len(b)):
        var c = Int(b[i])
        if c == 92:
            out += "\\\\"
        elif c == 34:
            out += '\\"'
        else:
            out += chr(c)
    out += '"'
    return out


def some_str(has: Bool, s: String) -> String:
    if has:
        return "Some(" + rust_debug_str(s) + ")"
    return "None"


def b2(v: Bool) -> String:
    return "true" if v else "false"


def b1(v: Bool) -> String:
    return "1" if v else "0"


def grid_str(g: GridImage) -> String:
    var s = "grid[" + String(g.rows) + "x" + String(g.columns) + " out" + String(g.output_width) + "x" + String(g.output_height) + " tiles"
    for i in range(len(g.tiles)):
        s += " " + hb(g.tiles[i])
    s += "]"
    return s


def fmt_data(d: AvifData) -> String:
    var s = "ft(" + fourcc_display(d.file_type.major_brand) + " " + String(d.file_type.minor_version) + " ["
    for i in range(len(d.file_type.compatible_brands)):
        s += fourcc_display(d.file_type.compatible_brands[i]) + ","
    s += "] still" + b1(d.file_type.is_still()) + " anim" + b1(d.file_type.is_animated()) + ") "
    s += "pit" + some_str(d.has_primary_item_type, fourcc_display(d.primary_item_type)) + " prim" + hb(d.primary_item)
    s += " alpha" + some_str(d.has_alpha_item, hb(d.alpha_item)) + " prem" + b1(d.premultiplied_alpha) + " "
    s += "ci["
    for i in range(len(d.color_information)):
        ref c = d.color_information[i]
        if c.kind == ColorKind.Nclx:
            s += "nclx(" + String(c.nclx.color_primaries) + "," + String(c.nclx.transfer_characteristics) + "," + String(c.nclx.matrix_coefficients) + "," + b1(c.nclx.full_range) + ");"
        elif c.kind == ColorKind.RestrictedIcc:
            s += "ricc(" + hb(c.icc) + ");"
        else:
            s += "prof(" + hb(c.icc) + ");"
    s += "] nclx"
    if d.has_nclx():
        var n = d.nclx()
        s += "Some((" + String(n.color_primaries) + ", " + String(n.transfer_characteristics) + ", " + String(n.matrix_coefficients) + ", " + b2(n.full_range) + "))"
    else:
        s += "None"
    var ii = d.icc_profile_index()
    s += " icc" + some_str(ii >= 0, hb(d.color_information[ii].icc) if ii >= 0 else String("")) + " "
    s += "ispe" + (String("Some((") + String(d.ispe.width) + ", " + String(d.ispe.height) + "))" if d.has_ispe else String("None"))
    s += " aispe" + (String("Some((") + String(d.alpha_ispe.width) + ", " + String(d.alpha_ispe.height) + "))" if d.has_alpha_ispe else String("None"))
    s += " irot" + (String("Some((") + String(d.irot.angle) + ", " + String(d.irot.degrees_ccw()) + "))" if d.has_irot else String("None"))
    s += " imir" + (String("Some((") + String(d.imir.axis) + ", " + b2(d.imir.is_vertical()) + ", " + b2(d.imir.is_horizontal()) + "))" if d.has_imir else String("None"))
    s += " tr["
    for i in range(len(d.transforms)):
        if d.transforms[i].kind == TransformKind.Rotation:
            s += "r" + String(d.transforms[i].value) + ";"
        else:
            s += "m" + String(d.transforms[i].value) + ";"
    s += "] pixi"
    if d.has_pixi:
        s += "Some(["
        for i in range(len(d.pixi_bits)):
            if i > 0:
                s += ", "
            s += String(Int(d.pixi_bits[i]))
        s += "])"
    else:
        s += "None"
    s += " "
    if d.has_av1c:
        var a = d.av1c.copy()
        s += "av1c(" + String(a.seq_profile) + "," + String(a.seq_level_idx_0) + "," + String(a.seq_tier_0) + "," + b1(a.high_bitdepth) + "," + b1(a.twelve_bit)
        s += "," + String(a.bit_depth) + "," + b1(a.monochrome) + "," + b1(a.chroma_subsampling_x) + "," + b1(a.chroma_subsampling_y) + "," + String(a.chroma_sample_position)
        s += "," + b1(a.initial_presentation_delay_present) + "," + String(a.initial_presentation_delay_minus_one) + "," + hb(a.config_obus) + ") "
    else:
        s += "av1c(none) "
    s += "clap"
    if d.has_clap:
        var c = d.clap
        s += "Some((" + String(c.width_n) + ", " + String(c.width_d) + ", " + String(c.height_n) + ", " + String(c.height_d) + ", " + String(c.horiz_off_n) + ", " + String(c.horiz_off_d) + ", " + String(c.vert_off_n) + ", " + String(c.vert_off_d) + "))"
    else:
        s += "None"
    s += " pasp" + (String("Some((") + String(d.pasp.h_spacing) + ", " + String(d.pasp.v_spacing) + "))" if d.has_pasp else String("None"))
    s += " exif" + some_str(d.has_exif, hb(d.exif)) + " "
    s += (grid_str(d.grid) if d.has_grid else String("nogrid")) + " " + (grid_str(d.alpha_grid) if d.has_alpha_grid else String("noagrid"))
    s += " ait" + some_str(d.has_alpha_item_type, fourcc_display(d.alpha_item_type)) + " derived" + b1(d.has_derived_items)
    return s


def limit_set(i: Int) -> ParseLimits:
    var l = ParseLimits.new()
    if i == 1:
        l.max_box_depth = 3
        l.max_box_count = 20
    elif i == 2:
        l.max_items = 2
        l.max_properties = 3
        l.max_associations = 4
        l.max_extents = 2
        l.max_references = 2
    elif i == 3:
        l.max_item_bytes = 20
        l.max_metadata_bytes = 16
        l.max_grid_tiles = 2
        l.ignore_oversized_icc = True
    elif i == 4:
        l.max_metadata_bytes = 8
        l.max_item_bytes = 1 << 20
    return l


def limit_name(i: Int) -> String:
    if i == 0:
        return "def"
    return "L" + String(i)


def describe(b: List[UInt8], all: Bool) -> String:
    var out = String()
    for i in range(5):
        if not all and i > 1:
            break
        var n = limit_name(i)
        try:
            var d = read_avif_with_limits(b, limit_set(i))
            out += n + " OK " + fmt_data(d) + " | "
        except e:
            out += n + " ERR " + String(e) + " | "
    return out


def mutate(base: List[UInt8], seed: UInt64, idx: Int) -> List[UInt8]:
    var st = seed + UInt64(idx) * UInt64(7919)
    var v = base.copy()
    var r = lcg(st)
    var lim = min(len(v), 700)
    var m = Int((r >> 61) & 3)
    if m == 0:
        var n = Int(lcg(st) >> 20) % (len(v) + 1)
        v.shrink(n)
    elif m == 1:
        var k = 1 + (Int(lcg(st) >> 40) % 3)
        for _ in range(k):
            var p = Int(lcg(st) >> 20) % lim
            var sh = Int((lcg(st) >> 40) & 7)
            v[p] = v[p] ^ (UInt8(1) << UInt8(sh))
    elif m == 2:
        var p = Int(lcg(st) >> 20) % max(max(lim - 4, 0), 1)
        var vals: List[Int] = [0, 1, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 255, 256, 65536, 8, 16]
        var val = vals[Int(lcg(st) >> 40) % 10]
        for i in range(4):
            if p + i < len(v):
                v[p + i] = UInt8((val >> (8 * (3 - i))) & 0xFF)
    else:
        var p = Int(lcg(st) >> 20) % lim
        v[p] = UInt8((lcg(st) >> 33) & 0xFF)
    return v^


def read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def main() raises:
    var dir = String(argv()[1])
    var text: String
    with open(dir + "/index.txt", "r") as f:
        text = f.read()
    var names = List[String]()
    for part in text.split("\n"):
        if part.byte_length() > 0:
            names.append(String(part))
    for ni in range(len(names)):
        var b = read_file(dir + "/" + names[ni])
        print("FILE " + names[ni] + " " + describe(b, True))
    for ni in range(len(names)):
        var name = names[ni]
        var b = read_file(dir + "/" + name)
        var n = 300
        if name.startswith("real_"):
            n = 60
        elif name.startswith("gen_"):
            n = 25
        var seed = UInt64(0xA1F0) + hash_str(name)
        for i in range(n):
            var m = mutate(b, seed, i)
            print("MUT " + name + " " + String(i) + " len" + String(len(m)) + " " + describe(m, i % 5 == 0))
