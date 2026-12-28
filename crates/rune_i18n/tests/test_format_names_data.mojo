# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/format/names_data.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream inline tests of format/names_data.rs (3 tests), ported as-is."""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.locale import NameWidth
from rune_i18n.format.names_data import (
    LOC_AR,
    LOC_EN,
    LOC_HE,
    LOC_ID,
    LOC_KO,
    LOC_LT,
    LOC_NB,
    LOC_ZH,
    LOC_ZH_HANT,
    NAMES_POOL,
    DateLayout,
    Span,
    am,
    layout_ordinal,
    locales,
    lookup,
    month_slice,
    months_abbr,
    months_format,
    months_wide,
    normalize_parts,
    pipe_nth,
    pm,
    span_present,
    split_12,
    split_7,
    weekday_slice,
    weekdays_abbr,
    weekdays_short,
    weekdays_wide,
)

def all_tags() -> List[String]:
    return [
        "en",
        "de",
        "fr",
        "es",
        "it",
        "pt",
        "nl",
        "pl",
        "ru",
        "uk",
        "cs",
        "sk",
        "hr",
        "sr",
        "ro",
        "hu",
        "fi",
        "sv",
        "nb",
        "da",
        "el",
        "tr",
        "ar",
        "he",
        "hi",
        "th",
        "vi",
        "id",
        "ms",
        "ja",
        "ko",
        "zh",
        "zh-Hant",
        "ca",
        "bg",
        "lt",
]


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


def split_keep_empty(s: String) -> List[String]:
    """Splits on '|' keeping empty pieces (Rust `split('|')`)."""
    var out = List[String]()
    var bytes = s.as_bytes()
    var start = 0
    for i in range(len(bytes) + 1):
        if i == len(bytes) or bytes[i] == 124:
            out.append(String(s[byte=start:i]))
            start = i + 1
    return out^


def all_nonempty(parts: List[String]) -> Bool:
    for p in parts:
        if p.byte_length() == 0:
            return False
    return True


def span_ok(sp: Span) -> Bool:
    return sp.lo <= sp.hi and sp.hi <= NAMES_POOL.byte_length()


def test_all_locales_decode_valid_utf8_and_match_digest() raises:
    assert_equal(NAMES_POOL.byte_length(), 12781)
    assert_true(NAMES_POOL.byte_length() < 65535)

    var expected_format = ["pl", "ru", "uk", "cs", "sk", "hr", "fi", "el", "ca", "lt"]
    var format_count = 0
    var digest = UInt64(0xCBF29CE484222325)
    var table = locales()
    var tags = all_tags()

    for i in range(len(tags)):
        var tag = tags[i]
        var loc = table[i]
        assert_equal(lookup(tag).id, i)

        var spans = [
            loc.months_wide,
            loc.months_abbr,
            loc.months_narrow,
            loc.weekdays_wide,
            loc.weekdays_abbr,
            loc.weekdays_short,
            loc.weekdays_narrow,
            loc.am,
            loc.pm,
        ]
        for sp in spans:
            assert_true(span_ok(sp), "bad span for " + tag)

        var months_list = [months_wide(loc), months_abbr(loc), month_slice(loc, NameWidth.Narrow)]
        for months in months_list:
            var parts = split_keep_empty(months)
            assert_equal(len(parts), 12, "months count for " + tag)
            assert_true(all_nonempty(parts), "empty month for " + tag)
        assert_equal(month_slice(loc, NameWidth.Wide), months_wide(loc))
        assert_equal(month_slice(loc, NameWidth.Abbreviated), months_abbr(loc))
        assert_equal(month_slice(loc, NameWidth.Short), months_abbr(loc))

        var wds_list = [
            weekdays_wide(loc),
            weekdays_abbr(loc),
            weekdays_short(loc),
            weekday_slice(loc, NameWidth.Narrow),
        ]
        for wds in wds_list:
            var parts = split_keep_empty(wds)
            assert_equal(len(parts), 7, "weekdays count for " + tag)
            assert_true(all_nonempty(parts), "empty weekday for " + tag)
        assert_equal(weekday_slice(loc, NameWidth.Wide), weekdays_wide(loc))
        assert_equal(weekday_slice(loc, NameWidth.Abbreviated), weekdays_abbr(loc))
        assert_equal(weekday_slice(loc, NameWidth.Short), weekdays_short(loc))

        assert_true(am(loc).byte_length() > 0 and pm(loc).byte_length() > 0, "empty am/pm for " + tag)

        var w12 = split_12(months_wide(loc))
        for k in range(len(w12)):
            assert_equal(pipe_nth(months_wide(loc), k), w12[k])
        var wd7 = split_7(weekdays_wide(loc))
        for k in range(len(wd7)):
            assert_equal(pipe_nth(weekdays_wide(loc), k), wd7[k])

        digest = fnv_str(digest, months_wide(loc))
        var fmt = months_format(loc)
        if fmt:
            assert_true(tag in expected_format, "unexpected months_format for " + tag)
            var parts = split_keep_empty(fmt.value())
            assert_equal(len(parts), 12, "format months count for " + tag)
            assert_true(all_nonempty(parts), "empty format month for " + tag)
            format_count += 1
            digest = fnv_byte(digest, 1)
            digest = fnv_str(digest, fmt.value())
        else:
            assert_false(span_present(loc.months_format), "none span for " + tag)
            digest = fnv_byte(digest, 0)

        var fields = [
            months_abbr(loc),
            month_slice(loc, NameWidth.Narrow),
            weekdays_wide(loc),
            weekdays_abbr(loc),
            weekdays_short(loc),
            weekday_slice(loc, NameWidth.Narrow),
            am(loc),
            pm(loc),
        ]
        for field in fields:
            digest = fnv_str(digest, field)
        digest = fnv_byte(digest, UInt8(layout_ordinal(loc.layout)))
        digest = fnv_byte(digest, UInt8(1) if loc.period_before_time else UInt8(0))

    assert_equal(format_count, len(expected_format))
    assert_equal(digest, UInt64(0xDB818FDDDDABDE89))


def test_none_span_distinct_from_empty_some_and_spot_checks() raises:
    var table = locales()
    var en = table[LOC_EN]
    var empty_some = en
    empty_some.months_format = Span(0, 0)
    var es = months_format(empty_some)
    assert_true(es.__bool__())
    assert_equal(es.value(), "")
    assert_false(months_format(en).__bool__())

    assert_equal(am(table[LOC_AR]), "ص")
    assert_equal(pm(table[LOC_AR]), "م")
    assert_equal(pipe_nth(months_format(table[LOC_LT]).value(), 2), "kovo")
    assert_equal(pipe_nth(weekdays_wide(table[LOC_ZH]), 0), "星期日")
    assert_equal(pipe_nth(weekdays_wide(table[LOC_ZH_HANT]), 0), "星期日")
    assert_equal(am(table[LOC_KO]), "오전")
    assert_equal(pm(table[LOC_KO]), "오후")
    assert_true(table[LOC_KO].period_before_time)

    assert_equal(lookup("zh-TW").id, LOC_ZH_HANT)
    assert_equal(lookup("zh_HK").id, LOC_ZH_HANT)
    assert_equal(lookup("zh-MO").id, LOC_ZH_HANT)
    assert_equal(lookup("zh-CN").id, LOC_ZH)
    assert_equal(lookup("nn").id, LOC_NB)
    assert_equal(lookup("no").id, LOC_NB)
    assert_equal(lookup("iw").id, LOC_HE)
    assert_equal(lookup("in").id, LOC_ID)
    assert_true(lookup("en-GB").layout == DateLayout.EnGb)
    assert_true(lookup("en-001").layout == DateLayout.EnGb)
    assert_true(lookup("en-US").layout == DateLayout.EnUs)
    assert_equal(lookup("aaaaaaaaa-GB").id, LOC_EN)
    assert_true(lookup("aaaaaaaaa-GB").layout == DateLayout.EnUs)
    assert_equal(lookup("café").id, LOC_EN)


def test_normalize_parts_and_pipe_nth_edge_cases() raises:
    var n = normalize_parts("  ZH_Hant_HK.UTF-8@collation=phonebook ")
    assert_equal(n.lang, "zh")
    assert_equal(n.script, "hant")
    assert_equal(n.region, "hk")

    n = normalize_parts("")
    assert_equal(n.lang, "en")
    assert_equal(n.script, "")
    assert_equal(n.region, "")

    n = normalize_parts("   .UTF-8@euro")
    assert_equal(n.lang, "en")
    assert_equal(n.script, "")
    assert_equal(n.region, "")

    n = normalize_parts("en_longscript_GB")
    assert_equal(n.lang, "en")
    assert_equal(n.script, "")
    assert_equal(n.region, "gb")

    n = normalize_parts("es-419")
    assert_equal(n.lang, "es")
    assert_equal(n.script, "")
    assert_equal(n.region, "419")

    n = normalize_parts("en-GB-Latn")
    assert_equal(n.lang, "en")
    assert_equal(n.script, "")
    assert_equal(n.region, "gb")

    n = normalize_parts("en-u-gb")
    assert_equal(n.lang, "en")
    assert_equal(n.script, "")
    assert_equal(n.region, "")

    n = normalize_parts("abcdefgh")
    assert_equal(n.lang, "abcdefgh")
    n = normalize_parts("abcdefghi")
    assert_equal(n.lang, "")

    n = normalize_parts("café")
    assert_equal(n.lang, "")
    n = normalize_parts("en-éé-GB")
    assert_equal(n.lang, "en")
    assert_equal(n.script, "")
    assert_equal(n.region, "gb")

    assert_equal(pipe_nth("a|b|c", 0), "a")
    assert_equal(pipe_nth("a|b|c", 2), "c")
    assert_equal(pipe_nth("a|b|c", 3), "")
    assert_equal(pipe_nth("a|b|c", 9223372036854775807), "")
    assert_equal(pipe_nth("a||c", 1), "")
    assert_equal(pipe_nth("a||c", 2), "c")
    assert_equal(pipe_nth("", 0), "")
    assert_equal(pipe_nth("", 4), "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
