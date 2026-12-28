# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/languages_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.languages import *


def eq(a: List[String], b: List[String]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_normalize_keeps_os_order() raises:
    var r = normalize(["ja-JP", "  en-US  ", "", "ja-JP", "\t", "de-DE"])
    assert_true(eq(r, ["ja-JP", "en-US", "de-DE"]))
    assert_equal(len(normalize(List[String]())), 0)


def test_push_tag() raises:
    var out: List[String] = ["zh-Hans-CN"]
    push_tag(out, " en-GB ")
    push_tag(out, "zh-Hans-CN")
    push_tag(out, "   ")
    assert_true(eq(out, ["zh-Hans-CN", "en-GB"]))


def units(s: String) -> List[UInt16]:
    var u = List[UInt16]()
    for b in s.as_bytes():
        u.append(UInt16(b))
    return u^


def test_parse_wide_multi_sz() raises:
    var buf = List[UInt16]()
    for e in ["zh-Hans-CN", "  en-US ", "zh-Hans-CN"]:
        buf.extend(units(String(e)))
        buf.append(0)
    buf.append(0)
    buf.extend(units("fr-FR"))
    assert_true(eq(parse_wide_multi_sz(buf), ["zh-Hans-CN", "en-US"]))


def test_parse_wide_multi_sz_takes_an_unterminated_single_entry() raises:
    assert_true(eq(parse_wide_multi_sz(units("de-DE")), ["de-DE"]))
    assert_equal(len(parse_wide_multi_sz(List[UInt16]())), 0)
    assert_equal(len(parse_wide_multi_sz([UInt16(0), UInt16(0)])), 0)


def test_posix_languages() raises:
    var v = Dict[String, String]()
    v["LANGUAGE"] = "sr_RS:hu_HU.UTF-8"
    v["LC_ALL"] = "POSIX"
    v["LC_MESSAGES"] = "en_GB.UTF-8"
    v["LANG"] = "sr_RS.UTF-8@latin"
    assert_true(eq(posix_languages(v), ["sr-RS", "hu-HU", "en-GB"]))
    var d = Dict[String, String]()
    d["LANGUAGE"] = "en_US:en_us:de-DE"
    d["LANG"] = "DE_de.UTF-8"
    assert_true(eq(posix_languages(d), ["en-US", "de-DE"]))


def test_posix_languages_is_empty_without_a_locale() raises:
    assert_equal(len(posix_languages(Dict[String, String]())), 0)
    var c = Dict[String, String]()
    c["LANG"] = "C.UTF-8"
    assert_equal(len(posix_languages(c)), 0)


def test_bcp47_lists() raises:
    assert_true(eq(parse_bcp47_tag_list(" de-DE , , en-US , de-DE , fr "), ["de-DE", "en-US", "fr"]))
    assert_equal(len(parse_bcp47_tag_list(" ,  , ")), 0)
    assert_true(eq(merge_bcp47_tag_lists("fr, en-US", "de-DE, en-US, fr, ja-JP"), ["fr", "en-US", "de-DE", "ja-JP"]))
    assert_true(eq(merge_bcp47_tag_lists("", "de-DE,en-US"), ["de-DE", "en-US"]))
    assert_true(eq(merge_bcp47_tag_lists("fr-CA, fr", ""), ["fr-CA", "fr"]))


def test_case_insensitive_dedup() raises:
    assert_true(eq(normalize(["en-US", "en-us", "DE-de", "de-DE", "zh-Hans-CN", "zh-hans-cn"]), ["en-US", "DE-de", "zh-Hans-CN"]))
    var out: List[String] = ["en-US"]
    push_tag(out, "en-us")
    push_tag(out, "EN-US")
    push_tag(out, "fr-CA")
    push_tag(out, "FR-ca")
    assert_true(eq(out, ["en-US", "fr-CA"]))
    assert_true(eq(parse_bcp47_tag_list("en-US, en-us, de-DE, DE-de"), ["en-US", "de-DE"]))
    assert_true(eq(merge_bcp47_tag_lists("en-US, fr-CA", "en-us, de-DE, FR-ca"), ["en-US", "fr-CA", "de-DE"]))
    assert_true(eq(merge_bcp47_tag_lists("en-us", "en-US, ja-JP"), ["en-us", "ja-JP"]))


def test_android_store() raises:
    var s = AndroidLanguages()
    assert_true(not s.android_languages())
    assert_true(eq(s.set_android_languages_merged("", "de-DE, en-US"), ["de-DE", "en-US"]))
    assert_true(eq(s.android_languages().value(), ["de-DE", "en-US"]))
    assert_true(eq(s.set_android_languages_merged("fr, de-DE", "de-DE, en-US"), ["fr", "de-DE", "en-US"]))
    assert_true(eq(s.set_android_languages_from_tags("ja-JP, en-US, ja-JP"), ["ja-JP", "en-US"]))
    assert_true(eq(s.android_languages().value(), ["ja-JP", "en-US"]))
    s.clear_android_languages()
    assert_true(not s.android_languages())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
