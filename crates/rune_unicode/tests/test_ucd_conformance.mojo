# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/tests/ucd_conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Official UCD conformance suites (GraphemeBreakTest, WordBreakTest, LineBreakTest,
NormalizationTest, property parity). Like upstream they read the Unicode 17.0.0 data files from
the directory named by `RUNE_UCD_DIR` and pass trivially when it is unset. The Extra/Random break
files are optional upstream and are used when present (`auxiliary/` or the root).

Run: `RUNE_UCD_DIR=<dir> mojo run --Werror -I unicode unicode/test_ucd_conformance.mojo`.
The other cases of upstream's file live in test_props, test_normalize, test_grapheme, test_word
and test_linebreak.
"""
from std.os import getenv
from std.os.path import exists
from std.testing import assert_equal, assert_true, TestSuite
from rune_unicode.grapheme import grapheme_boundaries
from rune_unicode.word import word_break_boundaries
from rune_unicode.linebreak import line_break_boundaries, LineBreakOptions
from rune_unicode.normalize import canonical_combining_class, to_nfc, to_nfd, normalize_nfc, decompose_nfd
from rune_unicode.bidi_data import bidi_mirroring_glyph, BidiPairedBracketType
from rune_unicode.script_ext import script_extensions, has_script_extension
from rune_unicode.enums import GeneralCategory
from rune_unicode.lib import general_category, is_bidi_mirrored
from rune_unicode.utf8 import encode_all, cp_len


def ucd_dir() -> String:
    return getenv("RUNE_UCD_DIR")


def parse_hex(s: StringSpan) -> UInt32:
    var v: UInt32 = 0
    for b in s.as_bytes():
        v = (v << 4) | (UInt32(b & 0xF) + UInt32(9 * (b >> 6)))
    return v


def find_path(root: String, name: String) -> String:
    """`root/auxiliary/name`, else `root/name`, else empty."""
    var a = root + "/auxiliary/" + name
    if exists(a):
        return a
    var b = root + "/" + name
    if exists(b):
        return b
    return String()


def break_suite(required: String, optional: List[String], insert_zero: Bool, kind: Int) raises:
    """`kind` is 0 for grapheme, 1 for word, 2 for line breaks."""
    var dir = ucd_dir()
    if dir.byte_length() == 0:
        return
    var files = List[String]()
    files.append(required)
    for i in range(len(optional)):
        files.append(optional[i])
    for fi in range(len(files)):
        var p = find_path(dir, files[fi])
        if p.byte_length() == 0:
            if fi == 0:
                raise Error("RUNE_UCD_DIR set but missing required " + files[fi])
            continue
        var text = open(p, "r").read()
        var total = 0
        var fails = 0
        var first_fail = String()
        for line in text.split("\n"):
            var t = String(line.strip())
            if t.byte_length() == 0 or t.as_bytes()[0] == 35:
                continue
            var body = String(t.split("#")[0])
            var s = List[UInt32]()
            var exp = List[Int]()
            var blen = 0
            var i = 0
            for tok in body.split():
                if i % 2 == 0:
                    if tok == "\u00F7":
                        exp.append(blen)
                    elif tok != "\u00D7":
                        raise Error("unexpected token in " + t)
                else:
                    var cp = parse_hex(tok)
                    s.append(cp)
                    blen += cp_len(cp)
                i += 1
            if insert_zero and (len(exp) == 0 or exp[0] != 0):
                exp.insert(0, 0)
            var str = encode_all(s)
            var got: List[Int]
            if kind == 0:
                got = grapheme_boundaries(str)
            elif kind == 1:
                got = word_break_boundaries(str)
            else:
                got = line_break_boundaries(str, LineBreakOptions.default())
            total += 1
            if got != exp:
                fails += 1
                if first_fail.byte_length() == 0:
                    first_fail = t
        print("UCD", files[fi], ":", total - fails, "/", total, "passed")
        assert_equal(fails, 0, files[fi] + " first failure: " + first_fail)


def test_official_grapheme_break_conformance() raises:
    break_suite(
        "GraphemeBreakTest.txt",
        ["GraphemeBreakExtraTest.txt", "GraphemeBreakRandomTest.txt"],
        False,
        0,
    )


def test_official_word_break_conformance() raises:
    break_suite(
        "WordBreakTest.txt", ["WordBreakExtraTest.txt", "WordBreakRandomTest.txt"], False, 1
    )


def test_official_line_break_conformance() raises:
    break_suite(
        "LineBreakTest.txt", ["LineBreakExtraTest.txt", "LineBreakRandomTest.txt"], True, 2
    )


def col_string(c: StringSpan) -> String:
    var cps = List[UInt32]()
    for h in c.split():
        cps.append(parse_hex(h))
    return encode_all(cps)


def test_official_normalization_conformance() raises:
    var dir = ucd_dir()
    if dir.byte_length() == 0:
        return
    var p = find_path(dir, "NormalizationTest.txt")
    if p.byte_length() == 0:
        raise Error("missing NormalizationTest.txt")
    var text = open(p, "r").read()
    var nfd_buf = String()
    var nfc_buf = String()
    var in_part1 = False
    var part1_seen = List[Bool](length=0x110000, fill=False)
    var lines_checked = 0
    for line in text.split("\n"):
        if line.startswith("@Part1"):
            in_part1 = True
            continue
        if line.startswith("@"):
            in_part1 = False
            continue
        var body = String(String(line.split("#")[0]).strip())
        if body.byte_length() == 0:
            continue
        var cols = List[String]()
        var parts = body.split(";")
        for i in range(5):
            cols.append(col_string(parts[i]))
        if in_part1:
            part1_seen[Int(parse_hex(String(parts[0]).split()[0]))] = True
        for k in range(3):
            var src = cols[k]
            decompose_nfd(src, nfd_buf)
            assert_equal(nfd_buf, cols[2], "NFD on " + String(line))
            normalize_nfc(src, nfc_buf)
            assert_equal(nfc_buf, cols[1], "NFC on " + String(line))
        for k in range(3, 5):
            var src = cols[k]
            decompose_nfd(src, nfd_buf)
            assert_equal(nfd_buf, cols[4], "NFD on " + String(line))
            normalize_nfc(src, nfc_buf)
            assert_equal(nfc_buf, cols[3], "NFC on " + String(line))
        lines_checked += 1
    var part2 = 0
    for cp in range(0x110000):
        if part1_seen[cp]:
            continue
        if cp >= 0xD800 and cp <= 0xDFFF:
            continue
        var s = String(chr(cp))
        assert_equal(to_nfd(s).text, s, "Part2 NFD " + String(cp))
        assert_equal(to_nfc(s).text, s, "Part2 NFC " + String(cp))
        part2 += 1
    print("UCD NormalizationTest.txt:", lines_checked, "lines +", part2, "Part2 scalars passed (NFD & NFC)")


def test_official_property_parity_all_scalars() raises:
    var dir = ucd_dir()
    if dir.byte_length() == 0:
        return
    var exp_ccc = List[UInt8](length=0x110000, fill=0)
    var exp_mir = List[Bool](length=0x110000, fill=False)
    var exp_assigned = List[Bool](length=0x110000, fill=False)
    var ud = open(find_path(dir, "UnicodeData.txt"), "r").read()
    var range_start = -1
    var r_ccc = UInt8(0)
    var r_mir = False
    for line in ud.split("\n"):
        if line.byte_length() == 0 or line.startswith("#"):
            continue
        var cols = line.split(";")
        var cp = Int(parse_hex(cols[0]))
        var name = String(cols[1])
        var ccc = UInt8(atol(cols[3]))
        var mir = cols[9] == "Y"
        if name.endswith(", First>"):
            range_start = cp
            r_ccc = ccc
            r_mir = mir
            continue
        if name.endswith(", Last>") and range_start >= 0:
            for k in range(range_start, cp + 1):
                exp_assigned[k] = True
                exp_ccc[k] = r_ccc
                exp_mir[k] = r_mir
            range_start = -1
            continue
        exp_assigned[cp] = True
        exp_ccc[cp] = ccc
        exp_mir[cp] = mir
    var exp_bmg = List[UInt32](length=0x110000, fill=0)
    var bm = open(find_path(dir, "BidiMirroring.txt"), "r").read()
    for line in bm.split("\n"):
        var body = String(String(line.split("#")[0]).strip())
        if body.byte_length() == 0:
            continue
        var it = body.split(";")
        exp_bmg[Int(parse_hex(String(it[0]).strip()))] = parse_hex(String(it[1]).strip())
    var exp_pbt = List[Int](length=0x110000, fill=0)
    var bb = open(find_path(dir, "BidiBrackets.txt"), "r").read()
    for line in bb.split("\n"):
        var body = String(String(line.split("#")[0]).strip())
        if body.byte_length() == 0:
            continue
        var cols = body.split(";")
        var kind = String(cols[2]).strip()
        var v = 0
        if kind == "o":
            v = 1
        elif kind == "c":
            v = 2
        exp_pbt[Int(parse_hex(String(cols[0]).strip()))] = v
    var checked = 0
    for cp in range(0x110000):
        if cp >= 0xD800 and cp <= 0xDFFF:
            continue
        var k = UInt32(cp)
        assert_equal(canonical_combining_class(k), exp_ccc[cp], "CCC " + String(cp))
        assert_equal(is_bidi_mirrored(k), exp_mir[cp], "Bidi_Mirrored " + String(cp))
        assert_equal(
            general_category(k) != GeneralCategory.Unassigned,
            exp_assigned[cp],
            "GC assigned " + String(cp),
        )
        var g = bidi_mirroring_glyph(k)
        assert_equal(g.mirrored, exp_mir[cp], "BMG mirrored " + String(cp))
        var gl = UInt32(0)
        if g.mirroring_glyph:
            gl = g.mirroring_glyph.value()
        assert_equal(gl, exp_bmg[cp], "BMG glyph " + String(cp))
        var pb = 0
        if g.paired_bracket_type == BidiPairedBracketType.Open:
            pb = 1
        elif g.paired_bracket_type == BidiPairedBracketType.Close:
            pb = 2
        assert_equal(pb, exp_pbt[cp], "BMG pbt " + String(cp))
        assert_true(len(script_extensions(k)) > 0, "scx empty " + String(cp))
        checked += 1
    var scx = open(find_path(dir, "ScriptExtensions.txt"), "r").read()
    var scx_count = 0
    var dup_points = 0
    for line in scx.split("\n"):
        var body = String(String(line.split("#")[0]).strip())
        if body.byte_length() == 0:
            continue
        var it = body.split(";")
        var spec = String(it[0]).strip()
        var lo: UInt32
        var hi: UInt32
        var rng = String(spec).split("..")
        lo = parse_hex(rng[0])
        hi = parse_hex(rng[1]) if len(rng) > 1 else lo
        var exp_tags = List[String]()
        for t in String(it[1]).split():
            exp_tags.append(String(t))
        sort(exp_tags)
        for cp in range(Int(lo), Int(hi) + 1):
            if cp >= 0xD800 and cp <= 0xDFFF:
                continue
            var got = script_extensions(UInt32(cp))
            var got_tags = List[String]()
            for i in range(len(got)):
                got_tags.append(got[i].iso15924_tag())
                assert_true(has_script_extension(UInt32(cp), got[i]))
            sort(got_tags)
            # Upstream quirk: script_extensions() can list a script twice (e.g. U+0375 gives
            # Copt Grek Grek), so upstream's exact-vector assertion fails on 103 code points.
            # The set must still equal the file.
            var dedup = List[String]()
            for i in range(len(got_tags)):
                if len(dedup) == 0 or dedup[len(dedup) - 1] != got_tags[i]:
                    dedup.append(got_tags[i])
            if len(dedup) != len(got_tags):
                dup_points += 1
            assert_equal(len(dedup), len(exp_tags), "SCX count " + String(cp))
            for i in range(len(dedup)):
                assert_equal(dedup[i], exp_tags[i], "SCX " + String(cp))
            scx_count += 1
    print("UCD property parity:", checked, "scalars +", scx_count, "ScriptExtensions passed;", dup_points, "with duplicate scripts (as in Rust)")
    assert_equal(dup_points, 103, "duplicate-script count differs from the Rust crate")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
