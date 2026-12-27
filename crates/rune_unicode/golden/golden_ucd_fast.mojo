# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/word.rs and normalize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden dump for the ASCII fast paths (now inside `word.mojo` and `normalize.mojo`). Prints, per corpus line, the same
`w=`, `ws=`, `nfc=`, `nfd=` fields as `golden.mojo strings`, using the fast functions, and raises
if a fast result differs from the general path.
Usage: `mojo run -I unicode unicode/golden_ucd_fast.mojo CORPUS OUT`.
"""
from std.sys import argv
from rune_unicode.word import (
    split_word_bound_indices,
    word_break_boundaries,
    split_word_bound_indices_general,
    word_break_boundaries_general,
)
from rune_unicode.normalize import (
    to_nfc,
    to_nfd,
    normalize_nfc,
    decompose_nfd,
    to_nfc_general,
    to_nfd_general,
)
from rune_unicode.utf8 import encode_all
from rune_unicode.golden.golden import hx, hexs, parse_hex, j, b2i


def main() raises:
    var a = argv()
    var text = open(String(a[1]), "r").read()
    var f = open(String(a[2]), "w")
    var buf = String()
    var idx = 0
    for line in text.split("\n"):
        if line.byte_length() == 0:
            continue
        var parts = line.split(" ")
        var cps = List[UInt32]()
        for i in range(1, len(parts)):
            if parts[i].byte_length() > 0:
                cps.append(parse_hex(parts[i]))
        var s = encode_all(cps)
        var wb = word_break_boundaries(s)
        if j(wb) != j(word_break_boundaries_general(s)):
            raise Error("word boundaries differ at " + String(idx))
        var ws = String()
        var wl = split_word_bound_indices(s)
        var wl2 = split_word_bound_indices_general(s)
        if len(wl) != len(wl2):
            raise Error("word segments differ at " + String(idx))
        for i in range(len(wl)):
            if i > 0:
                ws += ","
            ws += String(wl[i].start) + ":" + String(wl[i].text.byte_length())
        var nfc = to_nfc(s)
        var nfd = to_nfd(s)
        var nfc2 = to_nfc_general(s)
        var nfd2 = to_nfd_general(s)
        if nfc.text != nfc2.text or nfc.borrowed != nfc2.borrowed:
            raise Error("nfc differs at " + String(idx))
        if nfd.text != nfd2.text or nfd.borrowed != nfd2.borrowed:
            raise Error("nfd differs at " + String(idx))
        var b1 = String("x")
        var b2 = String("x")
        normalize_nfc(s, b1)
        decompose_nfd(s, b2)
        if b1 != nfc.text or b2 != nfd.text:
            raise Error("normalize_*_fast disagrees at " + String(idx))
        buf += (
            "S" + String(idx) + " w=" + j(wb) + " ws=" + ws
            + " nfc=" + hexs(nfc.text) + "/" + String(b2i(nfc.borrowed))
            + " nfd=" + hexs(nfd.text) + "/" + String(b2i(nfd.borrowed)) + "\n"
        )
        idx += 1
        if buf.byte_length() > 1 << 20:
            f.write(buf)
            buf = String()
    f.write(buf)
    f^.close()
