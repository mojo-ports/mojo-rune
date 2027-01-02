# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/system_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream system tests, ported as-is where the platform allows (6 of 7).

Not ported (reason):
- windows_preferred_languages_queries_profile_and_ui_apis: Windows API (registry, GetUserPreferredUILanguages) and a worker thread.

The Android test only exercises the host-synced language store (`AndroidLanguages`) and `negotiate`, so it
runs on any host; the process-wide static is an explicit local value.
"""

from std.testing import assert_equal, TestSuite
from rune_core.languages import AndroidLanguages, normalize, parse_wide_multi_sz, posix_languages
from rune_i18n.locale import negotiate


def encode_utf16(s: String) -> List[UInt16]:
    var out = List[UInt16]()
    for cp in s.codepoints():
        var v = Int(cp.to_u32())
        if v >= 0x10000:
            var u = v - 0x10000
            out.append(UInt16(0xD800 + (u >> 10)))
            out.append(UInt16(0xDC00 + (u & 0x3FF)))
        else:
            out.append(UInt16(v))
    return out^


def encode_multi_sz(entries: List[String]) -> List[UInt16]:
    var buf = List[UInt16]()
    for i in range(len(entries)):
        var units = encode_utf16(entries[i])
        for j in range(len(units)):
            buf.append(units[j])
        buf.append(0)
    buf.append(0)
    return buf^


def test_posix_languages_follows_priority_normalizes_and_deduplicates() raises:
    var vars = Dict[String, String]()
    vars["LANGUAGE"] = "zh_CN:de_AT.UTF-8@euro:C::zh_CN"
    vars["LC_ALL"] = "POSIX"
    vars["LC_MESSAGES"] = "en_US.UTF-8"
    vars["LANG"] = "de_AT.UTF-8"
    var got = posix_languages(vars)
    var want = List[String]()
    want.append("zh-CN")
    want.append("de-AT")
    want.append("en-US")
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def test_posix_languages_returns_empty_for_c_posix_and_missing_vars() raises:
    var empty = Dict[String, String]()
    assert_equal(len(posix_languages(empty)), 0)

    var c_vars = Dict[String, String]()
    c_vars["LANGUAGE"] = "C:POSIX:"
    c_vars["LANG"] = "C.UTF-8"
    assert_equal(len(posix_languages(c_vars)), 0)


def test_parse_wide_multi_sz_reads_double_nul_buffer_and_stops_at_sentinel() raises:
    var entries = List[String]()
    entries.append("zh-Hans-CN")
    entries.append("  en-US  ")
    entries.append("zh-Hans-CN")
    entries.append("it-IT")
    var buf = encode_multi_sz(entries)
    # Trailing junk after the double-NUL terminator must be ignored.
    var junk = encode_utf16("fr-FR")
    for j in range(len(junk)):
        buf.append(junk[j])
    buf.append(0)
    buf.append(0)
    var got = parse_wide_multi_sz(buf)
    var want = List[String]()
    want.append("zh-Hans-CN")
    want.append("en-US")
    want.append("it-IT")
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def test_parse_wide_multi_sz_handles_empty_leading_nul_and_unterminated_buffers() raises:
    var none = List[UInt16]()
    assert_equal(len(parse_wide_multi_sz(none)), 0)
    var one_nul = List[UInt16]()
    one_nul.append(0)
    assert_equal(len(parse_wide_multi_sz(one_nul)), 0)
    var two_nul = List[UInt16]()
    two_nul.append(0)
    two_nul.append(0)
    assert_equal(len(parse_wide_multi_sz(two_nul)), 0)
    var leading = List[UInt16]()
    leading.append(0)
    leading.append(UInt16(101))
    leading.append(UInt16(110))
    leading.append(0)
    leading.append(0)
    assert_equal(len(parse_wide_multi_sz(leading)), 0)

    # Whitespace-only entries are skipped without halting later valid entries.
    var spaced_in = List[String]()
    spaced_in.append("  ")
    spaced_in.append("ja-JP")
    spaced_in.append("\t")
    spaced_in.append("en-GB")
    var spaced = parse_wide_multi_sz(encode_multi_sz(spaced_in))
    assert_equal(len(spaced), 2)
    assert_equal(spaced[0], "ja-JP")
    assert_equal(spaced[1], "en-GB")

    # A missing trailing NUL still decodes the single entry.
    var unterminated = encode_utf16("de-DE")
    var got = parse_wide_multi_sz(unterminated)
    assert_equal(len(got), 1)
    assert_equal(got[0], "de-DE")


def test_normalize_trims_and_deduplicates_preserving_order() raises:
    var items = List[String]()
    items.append("  zh-CN ")
    items.append("")
    items.append("en-US")
    items.append("zh-CN")
    items.append("   ")
    items.append("it-IT")
    var got = normalize(items)
    var want = List[String]()
    want.append("zh-CN")
    want.append("en-US")
    want.append("it-IT")
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def _l(*items: String) -> List[String]:
    var out = List[String]()
    for i in range(len(items)):
        out.append(items[i])
    return out^


def _assert_list(got: List[String], want: List[String]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(want)):
        assert_equal(got[i], want[i])


def test_android_system_languages_reads_shared_store_and_tracks_live_updates() raises:
    var store = AndroidLanguages()
    store.clear_android_languages()
    var supported = _l("en", "de-DE", "fr")

    # Before the Android host pushes LocaleList, fall back to POSIX env resolution.
    var fb = store.android_languages()
    assert_equal(Bool(fb), False)

    _assert_list(store.set_android_languages_merged("", "de-DE,en-US"), _l("de-DE", "en-US"))
    var initial = store.android_languages().value().copy()
    _assert_list(initial, _l("de-DE", "en-US"))
    assert_equal(negotiate(initial, supported).value(), 1)

    _assert_list(
        store.set_android_languages_merged("fr, en-US", "de-DE, en-US, fr"), _l("fr", "en-US", "de-DE")
    )
    var per_app = store.android_languages().value().copy()
    _assert_list(per_app, _l("fr", "en-US", "de-DE"))
    assert_equal(negotiate(per_app, supported).value(), 2)

    _assert_list(store.set_android_languages_from_tags("de-DE, en-US, de-DE"), _l("de-DE", "en-US"))
    var restored = store.android_languages().value().copy()
    _assert_list(restored, _l("de-DE", "en-US"))
    assert_equal(negotiate(restored, supported).value(), 1)

    store.clear_android_languages()
    assert_equal(Bool(store.android_languages()), False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
