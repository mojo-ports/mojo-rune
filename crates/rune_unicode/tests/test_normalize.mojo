# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/normalize_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Normalization tests: `normalize_fast_tests.rs` plus the normalization cases of
`tests/ucd_conformance.rs`."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_unicode.normalize import (
    canonical_combining_class,
    decompose_canonical_one,
    compose_canonical,
    Decomposed,
    to_nfc,
    to_nfd,
    normalize_nfc,
    decompose_nfd,
)


def nfc_borrowed(input: String) raises:
    var r = to_nfc(input)
    assert_true(r.borrowed, "expected borrowed for " + input)
    assert_equal(r.text, input)
    var out = String("stale")
    normalize_nfc(input, out)
    assert_equal(out, input)


def nfc_owned(input: String, expected: String) raises:
    var r = to_nfc(input)
    assert_false(r.borrowed, "expected owned for " + input)
    assert_equal(r.text, expected)
    var out = String("stale")
    normalize_nfc(input, out)
    assert_equal(out, expected)


def repeat(s: String, n: Int) -> String:
    var o = String()
    for _ in range(n):
        o += s
    return o^


def test_ascii_lengths_and_boundaries() raises:
    var letters = String("abcdefghijklmnopqrstuvwxyz")
    for length in range(66):
        var s = String()
        for i in range(length):
            s += String(letters[byte = i % 26])
        nfc_borrowed(s)
        var d = to_nfd(s)
        assert_true(d.borrowed)
        var nfd = String("dirty")
        decompose_nfd(s, nfd)
        assert_equal(nfd, s)
    for offset in range(18):
        var nfc_str = repeat("x", offset) + "\u2014tail0123456789"
        nfc_borrowed(nfc_str)
        var nfd_str = repeat("x", offset) + "e\u0301tail0123456789"
        var expected = repeat("x", offset) + "\u00E9tail0123456789"
        nfc_owned(nfd_str, expected)


def test_ascii_holds_back_final_byte_before_combining_mark() raises:
    nfc_owned("a\u0301", "\u00E1")
    nfc_owned("ba\u0301", "b\u00E1")
    nfc_owned("hello\u0301", "hell\u00F3")
    nfc_owned("a\u0301b", "\u00E1b")
    nfc_owned("hello\u0301 world", "hell\u00F3 world")
    nfc_owned("1234567e\u0301", "1234567\u00E9")
    nfc_owned("12345678e\u0301", "12345678\u00E9")
    nfc_owned("123456789e\u0301", "123456789\u00E9")


def test_already_nfc_prose_and_scripts_borrow() raises:
    var samples: List[String] = [
        "",
        "a",
        "caf\u00E9",
        "na\u00EFve fa\u00E7ade r\u00E9sum\u00E9",
        "caf\u00E9 \u2014 great",
        "Wait\u2026 don\u2019t go!",
        "日本語テスト",
        "한국어 가나다 각",
        "Привет мир",
        "emoji \U0001F389\U0001F680 ok",
        "mixed ASCII \u2014 caf\u00E9 \u2014 日本語 \u2014 각 \u2014 ok",
        "ab\u0301",
        "x\u00E9\u0301y",
        "boundary\u02FFok",
    ]
    for i in range(len(samples)):
        nfc_borrowed(samples[i])


def test_latin_precomposed_plus_mark_reorders_and_recomposes() raises:
    nfc_owned("\u00E9\u0323", "\u1EB9\u0301")
    nfc_owned("caf\u00E9\u0323!", "caf\u1EB9\u0301!")
    nfc_owned("\u1E0A\u0323", "\u1E0C\u0307")
    nfc_owned("e\u0301\u0301", "\u00E9\u0301")
    nfc_borrowed("\u00E9\u0301")
    nfc_owned("a\u0302\u0301", "\u1EA5")
    nfc_owned("a\u0301\u0302", "\u00E1\u0302")
    nfc_owned("A\u0302\u0301", "\u1EA4")
    nfc_owned("A\u0301\u0302", "\u00C1\u0302")
    nfc_owned("e\u0302\u0323", "\u1EC7")


def test_hangul_composition_and_blocking() raises:
    nfc_owned("\u1100\u1161", "\uAC00")
    nfc_owned("\u1100\u1161\u11A8", "\uAC01")
    nfc_owned("\uAC00\u11A8", "\uAC01")
    nfc_borrowed("\uAC00")
    nfc_borrowed("\uAC01")
    nfc_borrowed("\uAC01\u11A8")
    nfc_borrowed("\uAC00\u0301\u11A8")
    nfc_borrowed("\u1100\u0301\u1161")
    nfc_owned("hi \u1100\u1161\u11A8 bye", "hi \uAC01 bye")
    nfc_owned("\uAC00 \uAC00\u11A8", "\uAC00 \uAC01")


def test_multi_starter_and_composition_exclusions() raises:
    nfc_owned("\u09C7\u09BE", "\u09CB")
    nfc_borrowed("\u09CB")
    nfc_borrowed("\u09C7\u0301\u09BE")
    nfc_owned("\u0CC6\u0CC2\u0CD5", "\u0CCB")
    nfc_owned("\u0DD9\u0DCF\u0DCA", "\u0DDD")
    nfc_owned("\u0F43", "\u0F42\u0FB7")
    nfc_owned("\u0F43a", "\u0F42\u0FB7a")
    nfc_owned("x\u0F43y", "x\u0F42\u0FB7y")
    nfc_borrowed("x\u0F42\u0FB7y")
    nfc_owned("\U0001D15E", "\U0001D157\U0001D165")
    nfc_borrowed("\U0001D157\U0001D165")
    nfc_owned("\u2126", "\u03A9")
    nfc_owned("\u212B", "\u00C5")
    nfc_owned("\u212A", "K")
    nfc_owned("\uF900", "\u8C48")
    nfc_owned("\U0002F800", "\u4E3D")
    nfc_owned("pre \u2126 \u2014 \u212B post", "pre \u03A9 \u2014 \u00C5 post")


def test_non_starter_decomposables_and_leading_marks() raises:
    nfc_owned("\u0344", "\u0308\u0301")
    nfc_borrowed("\u0308\u0301")
    nfc_owned("a\u0344b", "\u00E4\u0301b")
    nfc_owned("\u0F73", "\u0F71\u0F72")
    nfc_owned("a\u0F73b", "a\u0F71\u0F72b")
    nfc_owned("a\u0301\u0F73b", "\u00E1\u0F71\u0F72b")
    nfc_owned("a\u0301\u0F75", "\u00E1\u0F71\u0F74")
    nfc_owned("a\u0301\u0F81", "\u00E1\u0F71\u0F80")
    nfc_borrowed("\u0301")
    nfc_borrowed("\u0301a")
    nfc_borrowed("\u0323\u0301a")
    nfc_owned("\u0301\u0323", "\u0323\u0301")
    nfc_owned("\u0301\u0323a", "\u0323\u0301a")
    nfc_owned("\u0301\u0323 \u2014 ok", "\u0323\u0301 \u2014 ok")


def test_mark_runs_exceeding_inline_capacity_spill_and_sort() raises:
    var counts: List[Int] = [31, 32, 33, 34, 40, 45]
    for ci in range(len(counts)):
        var count = counts[ci]
        nfc_borrowed("\u00E1" + repeat("\u0301", count))
        nfc_owned("a" + repeat("\u0301", count), "\u00E1" + repeat("\u0301", count - 1))
        nfc_owned(
            "a" + repeat("\u0301", count) + "\u0323z",
            "\u1EA1" + repeat("\u0301", count) + "z",
        )
        var leading_expected = "\u0323" + repeat("\u0301", count)
        nfc_borrowed(leading_expected)
        nfc_owned(repeat("\u0301", count) + "\u0323", leading_expected)


def test_mixed_nfc_nfd_runs_and_compose_guard() raises:
    nfc_owned(
        "long ASCII prefix \u2014 caf\u00E9 \u2014 각 \U0001F389 e\u0301",
        "long ASCII prefix \u2014 caf\u00E9 \u2014 각 \U0001F389 \u00E9",
    )
    nfc_owned(
        "e\u0301 then long ASCII tail 0123456789 \u2014 caf\u00E9",
        "\u00E9 then long ASCII tail 0123456789 \u2014 caf\u00E9",
    )
    nfc_owned("e\u0301xe\u0301", "\u00E9x\u00E9")
    nfc_owned("\u00E9a\u0301", "\u00E9\u00E1")

    var nfd_clean = String("prefix0123456789 e\u0301 middle0123456789 \u1100\u1161\u11A8 end")
    var r = to_nfd(nfd_clean)
    assert_true(r.borrowed)
    assert_equal(r.text, nfd_clean)
    var nfc_mixed = String("prefix0123456789 \u00E9 middle0123456789 \uAC01 end")
    var r2 = to_nfd(nfc_mixed)
    assert_false(r2.borrowed)
    assert_equal(r2.text, nfd_clean)
    var buf = String("stale")
    decompose_nfd(nfc_mixed, buf)
    assert_equal(buf, nfd_clean)

    assert_false(Bool(compose_canonical(UInt32(ord("A")), 0)))
    assert_false(Bool(compose_canonical(UInt32(ord("A")), UInt32(ord("a")))))
    assert_false(Bool(compose_canonical(UInt32(ord("e")), 0x02FF)))
    assert_false(Bool(compose_canonical(0x1100, 0x007F)))
    assert_false(Bool(compose_canonical(0xAC00, UInt32(ord("A")))))


def test_ccc_decompose_compose() raises:
    assert_equal(Int(canonical_combining_class(UInt32(ord("A")))), 0)
    assert_equal(Int(canonical_combining_class(0x0300)), 230)
    assert_equal(Int(canonical_combining_class(0x0323)), 220)
    assert_equal(Int(canonical_combining_class(0x031B)), 216)

    match decompose_canonical_one(UInt32(ord("e"))):
        case Decomposed.Singleton(m):
            assert_equal(m, UInt32(ord("e")))
        case Decomposed.Expansion(_, _):
            assert_true(False)
    match decompose_canonical_one(0x212B):
        case Decomposed.Singleton(m):
            assert_equal(m, UInt32(0xC5))
        case Decomposed.Expansion(_, _):
            assert_true(False)
    match decompose_canonical_one(0x2126):
        case Decomposed.Singleton(m):
            assert_equal(m, UInt32(0x3A9))
        case Decomposed.Expansion(_, _):
            assert_true(False)
    match decompose_canonical_one(0x1F71):
        case Decomposed.Singleton(m):
            assert_equal(m, UInt32(0x3AC))
        case Decomposed.Expansion(_, _):
            assert_true(False)
    match decompose_canonical_one(0x1EC7):
        case Decomposed.Expansion(a, b):
            assert_equal(a, UInt32(0x1EB9))
            assert_equal(b, UInt32(0x302))
        case Decomposed.Singleton(_):
            assert_true(False)
    match decompose_canonical_one(0xAC00):
        case Decomposed.Expansion(a, b):
            assert_equal(a, UInt32(0x1100))
            assert_equal(b, UInt32(0x1161))
        case Decomposed.Singleton(_):
            assert_true(False)
    match decompose_canonical_one(0xAC01):
        case Decomposed.Expansion(a, b):
            assert_equal(a, UInt32(0xAC00))
            assert_equal(b, UInt32(0x11A8))
        case Decomposed.Singleton(_):
            assert_true(False)
    match decompose_canonical_one(0xFA6C):
        case Decomposed.Singleton(m):
            assert_true(m != 0xFA6C)
        case Decomposed.Expansion(_, _):
            assert_true(False)
    match decompose_canonical_one(0x2F800):
        case Decomposed.Singleton(m):
            assert_equal(m, UInt32(0x4E3D))
        case Decomposed.Expansion(_, _):
            assert_true(False)

    assert_equal(compose_canonical(UInt32(ord("a")), 0x0308).value(), UInt32(0xE4))
    assert_equal(compose_canonical(0x1EB9, 0x0302).value(), UInt32(0x1EC7))
    assert_equal(compose_canonical(0x09C7, 0x09BE).value(), UInt32(0x09CB))
    assert_equal(compose_canonical(0x1100, 0x1161).value(), UInt32(0xAC00))
    assert_equal(compose_canonical(0xAC00, 0x11A8).value(), UInt32(0xAC01))
    assert_false(Bool(compose_canonical(0x1D157, 0x1D165)))  # composition exclusion


def test_conformance_nfd_nfc() raises:
    var r = to_nfd("plain ascii")
    assert_true(r.borrowed)
    assert_equal(to_nfd("caf\u00E9").text, "cafe\u0301")
    assert_equal(to_nfd("\u1E0A\u0323").text, "D\u0323\u0307")
    assert_equal(to_nfc("D\u0307\u0323").text, "\u1E0C\u0307")
    assert_equal(to_nfc("각").text, "각")
    assert_equal(to_nfd("각").text, "\u1100\u1161\u11A8")
    var buf = String("stale")
    decompose_nfd("\u1EC7", buf)
    assert_equal(buf, "e\u0323\u0302")
    var out = String("dirty")
    normalize_nfc("e\u0302\u0323", out)
    assert_equal(out, "\u1EC7")


def test_long_combining_run_is_stable() raises:
    var above: List[String] = ["\u0300", "\u0301", "\u0302"]
    var below: List[String] = ["\u0316", "\u0323"]
    var input = String("A")
    for i in range(5000):
        input += above[i % 3]
    for i in range(5000):
        input += below[i % 2]
    var out = String()
    decompose_nfd(input, out)
    var expected = String("A")
    for i in range(5000):
        expected += below[i % 2]
    for i in range(5000):
        expected += above[i % 3]
    assert_equal(out, expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
