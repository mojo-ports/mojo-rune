# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/{options.rs,entities_tests.rs,util_fast_tests.rs}
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of the behavioural parts of upstream's `options`, `entities_tests` and `util_fast_tests`.

Not portable (they assert Rust table layout, not behaviour): `front_coded_table_invariants` block
offsets, `packed_table_layout_and_decode_round_trip` block/ULEB layout, `read_uleb_*`. Their
data checks are kept: the entity table digest/order/count and the punctuation range digest.
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_markdown.md_entities import decode_entity
from rune_markdown.md_tables import ENT_NAMES, N_ENT, N_PUNCT
from rune_markdown.tests.md_test_refpunct import REF_N, REF_RANGES
from rune_markdown.md_types import (
    ALL_BITS,
    ENABLE_MATH,
    ENABLE_TABLES,
    NO_TABLE_CELL_PADDING,
    TABLES_INTERRUPT_PARAGRAPH,
    Options,
)
from rune_markdown.md_testutil import u
from rune_markdown.md_util import _hex8_at, is_unicode_punctuation, push_cp, to_bytes

comptime FNV_OFFSET: UInt64 = 0xCBF29CE484222325
comptime FNV_PRIME: UInt64 = 0x100000001B3


def test_no_table_cell_padding_round_trips_without_changing_all() raises:
    assert_false(Options.all().contains(NO_TABLE_CELL_PADDING))
    assert_true(Options.from_bits_truncate(NO_TABLE_CELL_PADDING) == Options(NO_TABLE_CELL_PADDING))
    var combined = ENABLE_TABLES | NO_TABLE_CELL_PADDING
    assert_true(Options.from_bits_truncate(combined | (1 << 31)) == Options(combined))
    assert_equal(combined & ~ENABLE_MATH, combined)
    assert_false(Options.all().contains(TABLES_INTERRUPT_PARAGRAPH))
    assert_true(NO_TABLE_CELL_PADDING != TABLES_INTERRUPT_PARAGRAPH)
    assert_true(
        Options.from_bits_truncate(TABLES_INTERRUPT_PARAGRAPH) == Options(TABLES_INTERRUPT_PARAGRAPH)
    )
    var both = combined | TABLES_INTERRUPT_PARAGRAPH
    assert_true(Options.from_bits_truncate(both | (1 << 31)) == Options(both))


def fnv_bytes(mut h: UInt64, b: List[UInt8]):
    for i in range(len(b)):
        h = (h ^ UInt64(b[i])) * FNV_PRIME


def entity_name(row: Int) -> String:
    var raw = ENT_NAMES.as_bytes()
    var n = 32
    while n > 0 and raw[row * 32 + n - 1] == 32:
        n -= 1
    var out = List[UInt8]()
    for k in range(n):
        out.append(raw[row * 32 + k])
    return String(unsafe_from_utf8=Span(out))


def decode(s: String) -> Tuple[Bool, String, Int]:
    var b = to_bytes(s)
    var r = decode_entity(b, 0, len(b))
    return (r.ok, r.value, r.length)


def test_front_coded_table_invariants_and_round_trip() raises:
    """Count, order, name charset, decode round trip and the upstream FNV digest of all pairs."""
    assert_equal(N_ENT, 2125)
    var h = FNV_OFFSET
    var prev = String()
    var max_len = 0
    for i in range(N_ENT):
        var name = entity_name(i)
        var nb = to_bytes(name)
        assert_true(len(nb) >= 1, "empty name")
        for k in range(len(nb)):
            var c = nb[k]
            assert_true((c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122), name)
        if i > 0:
            assert_true(prev < name, "table out of order at " + name)
        if i == 0:
            assert_equal(name, "AElig")
        if i == N_ENT - 1:
            assert_equal(name, "zwnj")
        var wrapped = "&" + name + ";"
        var d = decode(wrapped)
        assert_true(d[0], "decode failed for " + name)
        assert_equal(d[2], wrapped.byte_length())
        var vb = to_bytes(d[1])
        assert_true(len(vb) > 0, "empty value")
        fnv_bytes(h, nb)
        h = h * FNV_PRIME
        fnv_bytes(h, vb)
        h = h * FNV_PRIME
        prev = name
        max_len = max(max_len, len(nb))
    assert_equal(max_len, 31)
    assert_true(h == 0xF4C56F45A8F83E8F, "entity table digest changed")


def expect_entity(name: String, value: String) raises:
    var d = decode("&" + name + ";")
    assert_true(d[0], name)
    assert_equal(d[1], value, name)


def expect_cps(name: String, a: Int, b: Int) raises:
    var s = u(a)
    if b != 0:
        s += u(b)
    expect_entity(name, s)


def test_named_entity_boundaries_and_negatives() raises:
    expect_entity("amp", "&")
    expect_entity("AMP", "&")
    expect_entity("lt", "<")
    expect_entity("LT", "<")
    expect_entity("gt", ">")
    expect_entity("GT", ">")
    expect_entity("quot", '"')
    expect_entity("QUOT", '"')
    expect_entity("nbsp", u(0xA0))
    expect_entity("NewLine", "\n")
    expect_entity("Tab", "\t")
    expect_entity("bsol", "\\")
    expect_cps("copy", 0xA9, 0)
    expect_cps("NotEqualTilde", 0x2242, 0x338)
    expect_cps("ThickSpace", 0x205F, 0x200A)
    expect_cps("CounterClockwiseContourIntegral", 0x2233, 0)
    expect_cps("SquareIntersection", 0x2293, 0)
    expect_cps("SquareSubset", 0x228F, 0)
    expect_cps("SquareSubsetEqual", 0x2291, 0)
    expect_cps("NotNestedGreaterGreater", 0x2AA2, 0x338)
    expect_cps("NotRightTriangle", 0x22EB, 0)
    expect_cps("NotRightTriangleBar", 0x29D0, 0x338)
    expect_cps("NotRightTriangleEqual", 0x22ED, 0)
    expect_cps("NotSquareSuperset", 0x2290, 0x338)
    expect_cps("NotSquareSupersetEqual", 0x22E3, 0)
    expect_cps("AElig", 0xC6, 0)
    expect_cps("aelig", 0xE6, 0)
    expect_cps("CHcy", 0x427, 0)
    expect_cps("COPY", 0xA9, 0)
    expect_cps("Cup", 0x22D3, 0)
    expect_cps("DoubleLongLeftRightArrow", 0x27FA, 0)
    expect_cps("Egrave", 0xC8, 0)
    expect_cps("NotGreaterGreater", 0x226B, 0x338)
    expect_cps("NotSucceedsEqual", 0x2AB0, 0x338)
    expect_cps("NotSucceedsSlantEqual", 0x22E1, 0)
    expect_cps("OverBar", 0x203E, 0)
    expect_cps("xdtri", 0x25BD, 0)
    expect_cps("yuml", 0xFF, 0)
    expect_cps("zacute", 0x17A, 0)
    expect_cps("zwj", 0x200D, 0)
    expect_cps("zwnj", 0x200C, 0)

    var missing: List[String] = [
        "", " ", "0", "a", "ZZZ", "~", "AElif", "AElig2", "CHcz", "COPX",
        "DoubleLongLeftRightArro", "DoubleLongLeftRightArrowX", "NotRightTriangleBa",
        "NotSquareSupersetEqua", "notanentity", "zacutd", "zwnj2",
        "CounterClockwiseContourIntegralX", "CounterClockwiseContourIntegralXX",
    ]
    missing.append(u(0xE9))
    for k in range(len(missing)):
        assert_false(decode("&" + missing[k] + ";")[0], "unexpected hit for " + missing[k])

    var a = decode("&amp;rest")
    assert_true(a[0] and a[1] == "&" and a[2] == 5)
    assert_false(decode("&amp")[0])
    assert_false(decode("&;")[0])
    assert_false(decode("&a;")[0])
    assert_false(decode("&notanentity;")[0])
    var cc = decode("&CounterClockwiseContourIntegral;")
    assert_true(cc[0] and cc[2] == 33)
    assert_false(decode("&CounterClockwiseContourIntegralX;")[0])
    var n1 = decode("&#38;")
    assert_true(n1[0] and n1[1] == "&" and n1[2] == 5)
    var n2 = decode("&#x26;")
    assert_true(n2[0] and n2[1] == "&" and n2[2] == 6)


def ref_start(i: Int) -> UInt32:
    return _hex8_at(REF_RANGES.as_bytes(), i * 16)


def ref_end(i: Int) -> UInt32:
    return _hex8_at(REF_RANGES.as_bytes(), i * 16 + 8)


def ref_is_punct(c: UInt32) -> Bool:
    if c < 128:
        return _ascii_punct(c)
    var lo = 0
    var hi = REF_N
    while lo < hi:
        var mid = (lo + hi) // 2
        if c < ref_start(mid):
            hi = mid
        elif c > ref_end(mid):
            lo = mid + 1
        else:
            return True
    return False


def _ascii_punct(c: UInt32) -> Bool:
    return (c >= 33 and c <= 47) or (c >= 58 and c <= 64) or (c >= 91 and c <= 96) or (c >= 123 and c <= 126)


def test_packed_table_layout_and_decode_round_trip() raises:
    """Range count and the upstream FNV-1a digest of the 335 reference ranges (little-endian u32 pairs)."""
    assert_equal(N_PUNCT, 335)
    assert_equal(REF_N, 335)
    var h = FNV_OFFSET
    var prev_end: UInt32 = 0
    for i in range(REF_N):
        var s = ref_start(i)
        var e = ref_end(i)
        assert_true(s <= e)
        if i > 0:
            assert_true(s > prev_end + 1, "ranges not strictly disjoint")
        prev_end = e
        for v in [s, e]:
            for sh in range(4):
                h = (h ^ UInt64((v >> UInt32(8 * sh)) & 0xFF)) * FNV_PRIME
    assert_equal(Int(prev_end), 0x1FBCA)
    assert_true(h == 0xFD88E5E6D48C9FD7, "punctuation range digest changed")


def test_is_unicode_punctuation_matches_reference_for_all_scalars() raises:
    var seen = 0
    var hits = 0
    for cp in range(0x110000):
        if cp >= 0xD800 and cp <= 0xDFFF:
            continue
        var c = UInt32(cp)
        var expected = ref_is_punct(c)
        var actual = is_unicode_punctuation(c)
        if actual != expected:
            raise Error("mismatch at U+" + hex(cp))
        seen += 1
        if actual:
            hits += 1
    assert_equal(seen, 1112064)
    assert_equal(hits, 8617)


def test_ascii_global_and_range_boundaries() raises:
    for b in range(128):
        assert_true(is_unicode_punctuation(UInt32(b)) == _ascii_punct(UInt32(b)))
    var cps: List[Int] = [0x80, 0xA0, 0xA1, 0xD7FF, 0xE000, 0x1FBCA, 0x1FBCB, 0x10FFFF]
    var want: List[Bool] = [False, False, True, False, False, True, False, False]
    for k in range(len(cps)):
        assert_true(is_unicode_punctuation(UInt32(cps[k])) == want[k], hex(cps[k]))
    for i in range(REF_N):
        var s = ref_start(i)
        var e = ref_end(i)
        assert_false(is_unicode_punctuation(s - 1))
        assert_true(is_unicode_punctuation(s))
        assert_true(is_unicode_punctuation(e))
        assert_false(is_unicode_punctuation(e + 1))
    # Every 32nd range start is a block head in upstream's packed layout.
    var block = 0
    while block * 32 < REF_N:
        var head = ref_start(block * 32)
        assert_false(is_unicode_punctuation(head - 1))
        assert_true(is_unicode_punctuation(head))
        block += 1
    assert_equal(block, 11)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
