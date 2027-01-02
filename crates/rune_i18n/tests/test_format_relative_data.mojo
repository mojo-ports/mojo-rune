# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format/relative_data.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream inline tests of format/relative_data.rs (2 tests), ported as-is.

Pointer equality (`core::ptr::eq(lookup(tag), &X)`) becomes locale-id equality. `size_of` is not ported
(no layout in Mojo); wrapping FNV multiplication is written out with 32-bit limbs.
"""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_i18n.format.mod import PLURAL_FEW, PLURAL_MANY, PLURAL_ONE, PLURAL_OTHER, plural_all
from rune_i18n.format.relative_data import (
    REL_AR,
    REL_DE,
    REL_EN,
    REL_HE,
    REL_ID,
    REL_NB,
    REL_POOL,
    REL_RU,
    REL_ZH,
    REL_ZH_HANT,
    UNIT_DAY,
    UNIT_MINUTE,
    UNIT_MONTH,
    UNIT_QUARTER,
    UNIT_SECOND,
    UNIT_WEEK,
    UNIT_YEAR,
    Span,
    auto_term,
    future,
    lookup,
    past,
    pool_str,
    relative_locales,
    select_unit_noun,
    split_pipe,
    unit_noun,
)


def all_tags() -> List[String]:
    var t = List[String]()
    for s in "en de fr es it pt nl pl ru uk cs sk hr sr ro hu fi sv nb da el tr ar he hi th vi id ms ja ko zh zh-Hant ca bg lt".split(" "):
        t.append(String(s))
    return t^


def fnv_mul(h: UInt64) -> UInt64:
    """Returns h * 0x100000001b3 mod 2^64 (FNV prime), using 32-bit limbs so nothing overflows."""
    var lo = h & 0xFFFFFFFF
    var hi = h >> 32
    var t0 = lo * 0x1B3
    var mid = (hi * 0x1B3 + lo * 0x100 + (t0 >> 32)) & 0xFFFFFFFF
    return (mid << 32) | (t0 & 0xFFFFFFFF)


def fnv_byte(h: UInt64, b: UInt8) -> UInt64:
    return fnv_mul(h ^ UInt64(b))


def fnv_str(h: UInt64, s: String) -> UInt64:
    """FNV-1a over the u32 little-endian byte length, then the bytes."""
    var n = UInt32(s.byte_length())
    var out = h
    for k in range(4):
        out = fnv_byte(out, UInt8((n >> UInt32(8 * k)) & 0xFF))
    for b in s.as_bytes():
        out = fnv_byte(out, b)
    return out


def check_span(span: Span, tag: String) raises:
    assert_true(span.lo <= span.hi, "inverted span for " + tag)
    assert_true(span.hi <= REL_POOL.byte_length(), "oob span for " + tag)


def test_all_locales_decode_valid_utf8_and_match_digest() raises:
    assert_equal(REL_POOL.byte_length(), 14553)
    assert_true(REL_POOL.byte_length() < 65535)

    var table = relative_locales()
    var tags = all_tags()
    assert_equal(len(table), 36)
    var digest = UInt64(0xCBF29CE484222325)

    for i in range(len(tags)):
        var tag = tags[i]
        ref loc = table[i]
        assert_equal(lookup(tag), i, "lookup mismatch for " + tag)

        var spans = [loc.future, loc.past, loc.now, loc.days, loc.weeks, loc.months, loc.quarters, loc.years]
        for s in spans:
            check_span(s, tag)
        for s in loc.units:
            check_span(s, tag)

        assert_true("{0}" in future(loc) and "{u}" in future(loc))
        assert_true("{0}" in past(loc) and "{u}" in past(loc))
        assert_true(pool_str(loc.now).byte_length() > 0)
        assert_equal(len(split_pipe(pool_str(loc.days))), 5, "days count for " + tag)
        for s in [loc.weeks, loc.months, loc.quarters, loc.years]:
            assert_equal(len(split_pipe(pool_str(s))), 3, "tri count for " + tag)

        digest = fnv_str(digest, future(loc))
        digest = fnv_str(digest, past(loc))
        for unit in range(8):
            var packed = pool_str(loc.units[unit])
            var parts = split_pipe(packed)
            var count = len(parts)
            assert_true(count == 1 or count == 2 or count == 4, "unit count for " + tag)
            for p in parts:
                assert_true(p.byte_length() > 0, "empty unit for " + tag)
            for cat in plural_all():
                assert_true(unit_noun(loc, unit, cat).byte_length() > 0)
            digest = fnv_str(digest, packed)
        for s in [loc.now, loc.days, loc.weeks, loc.months, loc.quarters, loc.years]:
            digest = fnv_str(digest, pool_str(s))

    assert_equal(digest, UInt64(0x8244A7F3638D6F03))


def opt_eq(got: Optional[String], want: String) raises:
    assert_true(Bool(got))
    assert_equal(got.value(), want)


def test_unit_noun_and_auto_term_branches() raises:
    for cat in plural_all():
        assert_equal(select_unit_noun("日", cat), "日")
        assert_equal(select_unit_noun("", cat), "")
        assert_equal(select_unit_noun("a|b|c", cat), "a|b|c")
        assert_equal(select_unit_noun("a|b|c|d|e", cat), "a|b|c|d|e")
        assert_equal(select_unit_noun("day|days", cat), "day" if cat == PLURAL_ONE else "days")
        var expected_four = String("other")
        if cat == PLURAL_ONE:
            expected_four = "one"
        elif cat == PLURAL_FEW:
            expected_four = "few"
        elif cat == PLURAL_MANY:
            expected_four = "many"
        assert_equal(select_unit_noun("one|few|many|other", cat), expected_four)

    var table = relative_locales()
    ref ru = table[REL_RU]
    assert_equal(unit_noun(ru, UNIT_DAY, PLURAL_ONE), "день")
    assert_equal(unit_noun(ru, UNIT_DAY, PLURAL_FEW), "дня")
    assert_equal(unit_noun(ru, UNIT_DAY, PLURAL_MANY), "дней")
    assert_equal(unit_noun(ru, UNIT_DAY, PLURAL_OTHER), "дня")

    ref en = table[REL_EN]
    opt_eq(auto_term(en, 0, UNIT_SECOND), "now")
    assert_false(Bool(auto_term(en, 1, UNIT_SECOND)))
    assert_false(Bool(auto_term(en, 0, UNIT_MINUTE)))
    assert_false(Bool(auto_term(en, -2, UNIT_DAY)))
    opt_eq(auto_term(en, -1, UNIT_DAY), "yesterday")
    opt_eq(auto_term(en, 0, UNIT_DAY), "today")
    opt_eq(auto_term(en, 1, UNIT_DAY), "tomorrow")
    assert_false(Bool(auto_term(en, 2, UNIT_DAY)))
    assert_false(Bool(auto_term(en, Int(Int64.min_finite), UNIT_DAY)))
    opt_eq(auto_term(table[REL_DE], -2, UNIT_DAY), "vorgestern")
    opt_eq(auto_term(table[REL_DE], 2, UNIT_DAY), "übermorgen")
    opt_eq(auto_term(en, -1, UNIT_WEEK), "last week")
    opt_eq(auto_term(en, 0, UNIT_MONTH), "this month")
    opt_eq(auto_term(en, 1, UNIT_QUARTER), "next quarter")
    opt_eq(auto_term(en, 1, UNIT_YEAR), "next year")

    assert_equal(lookup("zh-Hant"), REL_ZH_HANT)
    assert_equal(lookup("zh-TW"), REL_ZH_HANT)
    assert_equal(lookup("zh-CN"), REL_ZH)
    assert_equal(lookup("nn"), REL_NB)
    assert_equal(lookup("iw"), REL_HE)
    assert_equal(lookup("in"), REL_ID)
    assert_equal(lookup("aaaaaaaaa"), REL_EN)
    assert_equal(lookup("日本語"), REL_EN)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
