# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden dump: prints the same text as the scratch Rust crate (`unicode-golden props|strings`).

Usage: mojo run -I unicode unicode/golden.mojo props <out>
       mojo run -I unicode unicode/golden.mojo strings <corpus> <out>
"""
from std.sys import argv
from rune_unicode.lookup import lookup
from rune_unicode.props import CharProps
from rune_unicode.script import Script
from rune_unicode.script_ext import script_extensions, has_script_extension
from rune_unicode.bidi_data import bidi_mirroring_glyph
from rune_unicode.normalize import (
    canonical_combining_class,
    decompose_canonical_one,
    compose_canonical,
    Decomposed,
    to_nfc,
    to_nfd,
    normalize_nfc,
    decompose_nfd,
    decode_all,
)
from rune_unicode.grapheme import (
    grapheme_boundaries,
    grapheme_indices,
    prev_grapheme_boundary,
    next_grapheme_boundary,
    floor_grapheme_boundary,
    ceil_grapheme_boundary,
)
from rune_unicode.word import word_break_boundaries, split_word_bound_indices
from rune_unicode.linebreak import (
    line_break_boundaries,
    LineBreakOptions,
    LineBreakStrictness,
    LineBreakWordOption,
)
from rune_unicode.utf8 import push_cp, encode_all, char_from_u32


def hx(v: UInt64) -> String:
    if v == 0:
        return "0"
    var digits = "0123456789abcdef"
    var out = List[UInt8]()
    var x = v
    var d = digits.as_bytes()
    while x != 0:
        out.append(d[Int(x & 0xF)])
        x >>= 4
    var s = String()
    var i = len(out) - 1
    while i >= 0:
        s += chr(Int(out[i]))
        i -= 1
    return s^


def opts_of(k: Int) -> LineBreakOptions:
    if k == 18:
        return LineBreakOptions(LineBreakStrictness.Anywhere, LineBreakWordOption.Normal, False)
    var s = k // 6
    var w = (k // 2) % 3
    var ja = k % 2 == 1
    var st = LineBreakStrictness.Strict
    if s == 0:
        st = LineBreakStrictness.Loose
    elif s == 1:
        st = LineBreakStrictness.Normal
    var wo = LineBreakWordOption.Normal
    if w == 1:
        wo = LineBreakWordOption.BreakAll
    elif w == 2:
        wo = LineBreakWordOption.KeepAll
    return LineBreakOptions(st, wo, ja)


def j(v: List[Int]) -> String:
    var s = String()
    for i in range(len(v)):
        if i > 0:
            s += ","
        s += String(v[i])
    return s^


def b2i(b: Bool) -> Int:
    return 1 if b else 0


def dump_props(out_path: String) raises:
    var f = open(out_path, "w")
    var buf = String()
    for c in range(0x110000):
        if c >= 0xD800 and c <= 0xDFFF:
            continue
        var k = UInt32(c)
        var p = lookup(k)
        var dec: String
        var d = decompose_canonical_one(k)
        match d:
            case Decomposed.Singleton(m):
                dec = "S" + hx(UInt64(m))
            case Decomposed.Expansion(a, b):
                dec = "E" + hx(UInt64(a)) + "." + hx(UInt64(b))
        var scx = String()
        var sl = script_extensions(k)
        for i in range(len(sl)):
            if i > 0:
                scx += ","
            scx += String(Int(sl[i].to_u8()))
        var m = bidi_mirroring_glyph(k)
        var mg = String("-")
        if m.mirroring_glyph:
            mg = hx(UInt64(m.mirroring_glyph.value()))
        var pbt = 0
        if m.paired_bracket_type == m.paired_bracket_type.Open:
            pbt = 1
        elif m.paired_bracket_type == m.paired_bracket_type.Close:
            pbt = 2
        buf += (
            "P " + hx(UInt64(c)) + " " + hx(p.to_raw()) + " " + String(Int(canonical_combining_class(k)))
            + " " + dec + " " + scx + " " + String(Int(p.script().to_u8()))
            + " " + String(Int(p.general_category().to_u8()))
            + " " + String(Int(p.east_asian_width().to_u8()))
            + " " + String(Int(p.bidi_class().to_u8()))
            + " " + String(Int(p.indic_conjunct_break().to_u8()))
            + " " + String(Int(p.grapheme_cluster_break().to_u8()))
            + " " + String(Int(p.word_break().to_u8()))
            + " " + String(Int(p.line_break_class().to_u8()))
            + " " + mg + String(b2i(m.mirrored)) + String(pbt) + "\n"
        )
        buf += (
            "Q " + hx(UInt64(c)) + " " + String(b2i(p.is_emoji())) + String(b2i(p.is_emoji_presentation()))
            + String(b2i(p.is_emoji_modifier())) + String(b2i(p.is_emoji_modifier_base()))
            + String(b2i(p.is_extended_pictographic())) + String(b2i(p.is_variation_selector()))
            + String(b2i(p.is_regional_indicator())) + String(b2i(p.is_xid_start()))
            + String(b2i(p.is_xid_continue())) + String(b2i(p.is_id_start()))
            + String(b2i(p.is_id_continue())) + " "
            + String(b2i(has_script_extension(k, Script.Arabic)))
            + String(b2i(has_script_extension(k, Script.Latin)))
            + String(b2i(has_script_extension(k, Script.Han))) + "\n"
        )
        if buf.byte_length() > 1 << 20:
            f.write(buf)
            buf = String()
    # composition
    var combining = List[UInt32]()
    for c in range(0x300, 0x400):
        combining.append(UInt32(c))
    var extra: List[UInt32] = [
        0x1161, 0x1165, 0x1175, 0x11A7, 0x11A8, 0x11B0, 0x11C2, 0x11C3, 0x9BE, 0x9D7, 0xB3E, 0xBBE,
        0xCC2, 0xCD5, 0xCD6, 0xDCF, 0xDCA, 0xDDF, 0x1B35, 0x1D165, 0x1D16E, 0x110BA, 0x11127,
        0x1133E, 0x11357, 0x114B0, 0x115AF, 0x2000, 0x41, 0x0, 0x7F, 0xFFFF,
    ]
    for i in range(len(extra)):
        combining.append(extra[i])
    for c in range(0x110000):
        if c >= 0xD800 and c <= 0xDFFF:
            continue
        var d = decompose_canonical_one(UInt32(c))
        match d:
            case Decomposed.Expansion(a, b):
                var r = compose_canonical(a, b)
                var rs = String("-")
                if r:
                    rs = hx(UInt64(r.value()))
                buf += "C " + hx(UInt64(a)) + " " + hx(UInt64(b)) + " " + rs + "\n"
            case Decomposed.Singleton(_):
                pass
    var n_some = 0
    var n_none = 0
    for a in range(0x110000):
        if a >= 0xD800 and a <= 0xDFFF:
            continue
        if not (
            a < 0x3200
            or (a >= 0x10000 and a < 0x11800)
            or (a >= 0x1D150 and a < 0x1D170)
        ):
            continue
        for bi in range(len(combining)):
            var b = combining[bi]
            var r = compose_canonical(UInt32(a), b)
            if r:
                n_some += 1
                buf += "C " + hx(UInt64(a)) + " " + hx(UInt64(b)) + " " + hx(UInt64(r.value())) + "\n"
            else:
                n_none += 1
            if buf.byte_length() > 1 << 20:
                f.write(buf)
                buf = String()
    buf += "CN " + String(n_some) + " " + String(n_none) + "\n"
    f.write(buf)
    f^.close()


def hexs(s: String) -> String:
    var cps = decode_all(s)
    var o = String()
    for i in range(len(cps)):
        if i > 0:
            o += "."
        o += hx(UInt64(cps[i]))
    return o^


def parse_hex(s: StringSpan) -> UInt32:
    var v: UInt32 = 0
    for b in s.as_bytes():
        var d = UInt32(b & 0xF) + UInt32(9 * (b >> 6))
        v = (v << 4) | d
    return v


def dump_strings(corpus: String, out_path: String) raises:
    var text = open(corpus, "r").read()
    var f = open(out_path, "w")
    var buf = String()
    var reduced: List[Int] = [12, 9, 1, 11, 14, 18]
    var idx = 0
    for line in text.split("\n"):
        if line.byte_length() == 0:
            continue
        var parts = line.split(" ")
        var mode = String(parts[0])
        var cps = List[UInt32]()
        for i in range(1, len(parts)):
            if parts[i].byte_length() > 0:
                cps.append(parse_hex(parts[i]))
        var s = encode_all(cps)
        var l = String("S") + String(idx)
        l += " g=" + j(grapheme_boundaries(s)) + " w=" + j(word_break_boundaries(s))
        var ws = String()
        var wl = split_word_bound_indices(s)
        for i in range(len(wl)):
            if i > 0:
                ws += ","
            ws += String(wl[i].start) + ":" + String(wl[i].text.byte_length())
        l += " ws=" + ws
        var gs = String()
        var gl = grapheme_indices(s)
        for i in range(len(gl)):
            if i > 0:
                gs += ","
            gs += String(gl[i].start) + ":" + String(gl[i].text.byte_length())
        l += " gi=" + gs
        if mode == "F" or mode == "P" or mode == "N":
            for k in range(19):
                l += " l" + String(k) + "=" + j(line_break_boundaries(s, opts_of(k)))
        else:
            for ri in range(len(reduced)):
                var k = reduced[ri]
                l += " l" + String(k) + "=" + j(line_break_boundaries(s, opts_of(k)))
        var nfc = to_nfc(s)
        var nfd = to_nfd(s)
        var b1 = String("x")
        normalize_nfc(s, b1)
        var b2 = String("x")
        decompose_nfd(s, b2)
        if b1 != nfc.text or b2 != nfd.text:
            raise Error("normalize_* disagrees with to_*")
        l += " nfc=" + hexs(nfc.text) + "/" + String(b2i(nfc.borrowed))
        l += " nfd=" + hexs(nfd.text) + "/" + String(b2i(nfd.borrowed))
        if (mode == "F" or mode == "P") and s.byte_length() <= 48:
            var c = String()
            for at in range(s.byte_length() + 2):
                if at > 0:
                    c += " "
                c += (
                    String(prev_grapheme_boundary(s, at)) + "." + String(next_grapheme_boundary(s, at))
                    + "." + String(floor_grapheme_boundary(s, at)) + "." + String(ceil_grapheme_boundary(s, at))
                )
            l += " c=" + c
        buf += l + "\n"
        idx += 1
        if buf.byte_length() > 1 << 20:
            f.write(buf)
            buf = String()
    f.write(buf)
    f^.close()


def main() raises:
    var a = argv()
    if a[1] == "props":
        dump_props(String(a[2]))
    else:
        dump_strings(String(a[2]), String(a[3]))
