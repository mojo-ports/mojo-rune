# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-speech/src/utf16_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests for `Utf16Map`, SAPI 5 XML `<pitch>` offset mapping, and Web word-end fallback."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_speech.utf16 import (
    SapiXml,
    USIZE_MAX,
    Utf16Map,
    next_word_range,
    word_range_from_utf16,
)
from rune_unicode.utf8 import cp_at, utf8_len


def _sub(text: String, r: Tuple[Int, Int]) -> String:
    return String(text[byte=r[0] : r[1]])


def _u16_units(s: String) -> Int:
    """UTF-16 code-unit count of `s` (Rust `encode_utf16().count()`)."""
    var b = s.as_bytes()
    var n = s.byte_length()
    var i = 0
    var units = 0
    while i < n:
        var cp = cp_at(b, i)
        units += 2 if cp > 0xFFFF else 1
        i += utf8_len(b[i])
    return units


def test_ascii_and_multibyte_utf16_ranges() raises:
    var text = "Hello café 世界!"
    var map = Utf16Map(text)
    assert_equal(_sub(text, map.range(0, 5)), "Hello")
    # "café" starts at UTF-16 index 6, length 4.
    assert_equal(_sub(text, map.range(6, 4)), "café")
    # "世界" starts at UTF-16 index 11, length 2.
    assert_equal(_sub(text, map.range(11, 2)), "世界")


def test_astral_emoji_and_zwj_never_split_utf8_or_collapse() raises:
    var text = "a😀b 👨‍👩‍👧 end"
    var map = Utf16Map(text)
    assert_equal(_sub(text, map.range(1, 2)), "😀")
    # High surrogate alone snaps end UP to cover the whole emoji.
    assert_equal(_sub(text, map.range(1, 1)), "😀")
    # Low surrogate alone snaps start DOWN to cover the whole emoji.
    assert_equal(_sub(text, map.range(2, 1)), "😀")
    assert_equal(_sub(text, map.range(3, 1)), "b")

    # Exhaustive sweep over all (start, len) pairs including the ZWJ sequence.
    var total = map.utf16_len()
    var n = text.byte_length()
    for s in range(total + 3):
        for l in range(total + 3):
            var r = map.range(s, l)
            assert_true(r[0] <= r[1] and r[1] <= n)
            # Both ends must be char boundaries: the start byte is never a continuation byte.
            assert_true(r[0] == n or (text.as_bytes()[r[0]] & 0xC0) != 0x80)
            assert_true(r[1] == n or (text.as_bytes()[r[1]] & 0xC0) != 0x80)


def test_ns_not_found_and_usize_max_clamped_safely() raises:
    var text = "hello world"
    var map = Utf16Map(text)
    var n = text.byte_length()
    var ns_not_found = USIZE_MAX
    assert_true(not map.checked_range(ns_not_found, 5))
    assert_true(not map.checked_range(USIZE_MAX, USIZE_MAX))
    assert_equal(map.range(ns_not_found, 5), (n, n))
    assert_equal(map.range(USIZE_MAX, USIZE_MAX), (n, n))
    assert_equal(map.range(6, USIZE_MAX), (6, n))
    assert_equal(_sub(text, map.range(6, USIZE_MAX)), "world")


def _find_u16(sapi: SapiXml, needle: String) raises -> Tuple[Int, Int]:
    assert_true(Bool(sapi.xml.find(needle)))
    var pos = sapi.xml.find(needle).value()
    var start_u16 = _u16_units(String(sapi.xml[byte=0 : pos]))
    return (start_u16, _u16_units(needle))


def test_sapi_xml_pitch_entity_aware_offset_mapping() raises:
    var text = "A & B < \"C\" 'D' 🚀!"
    var sapi = SapiXml.build(text, 3)
    assert_true(sapi.xml.startswith('<pitch absmiddle="3">'))
    assert_true(sapi.xml.endswith("</pitch>"))
    assert_true("&amp;" in sapi.xml)
    assert_true("&lt;" in sapi.xml)
    assert_true("&quot;" in sapi.xml)
    assert_true("&apos;" in sapi.xml)

    # Locate each XML token in UTF-16 units and map it back to the original UTF-8 text.
    var sl = _find_u16(sapi, "&amp;")
    assert_equal(_sub(text, sapi.map_xml_utf16_range(sl[0], sl[1])), "&")
    # Partial entity slice snaps cleanly to cover '&'.
    assert_equal(_sub(text, sapi.map_xml_utf16_range(sl[0], 2)), "&")

    sl = _find_u16(sapi, "&lt;")
    assert_equal(_sub(text, sapi.map_xml_utf16_range(sl[0], sl[1])), "<")

    sl = _find_u16(sapi, "🚀")
    assert_equal(_sub(text, sapi.map_xml_utf16_range(sl[0], sl[1])), "🚀")
    assert_equal(_sub(text, sapi.map_xml_utf16_range(sl[0], 1)), "🚀")

    sl = _find_u16(sapi, "!")
    assert_equal(_sub(text, sapi.map_xml_utf16_range(sl[0], sl[1])), "!")

    # Out-of-bounds clamping never panics.
    var n = text.byte_length()
    assert_equal(sapi.map_xml_utf16_range(USIZE_MAX, 10), (n, n))


def test_web_char_length_zero_word_end_fallback() raises:
    var text = "Hello, don't café 日本語!"
    var map = Utf16Map(text)

    # Explicit charLength > 0 uses the exact UTF-16 span.
    assert_equal(_sub(text, word_range_from_utf16(text, map, 0, 5)), "Hello")

    # charLength == 0 scans forward to the word end.
    assert_equal(_sub(text, word_range_from_utf16(text, map, 0, 0)), "Hello")
    assert_equal(_sub(text, word_range_from_utf16(text, map, 7, 0)), "don't")
    assert_equal(_sub(text, word_range_from_utf16(text, map, 13, 0)), "café")
    assert_equal(_sub(text, word_range_from_utf16(text, map, 18, 0)), "日本語")
    # Punctuation at the start takes the single punctuation char.
    assert_equal(_sub(text, word_range_from_utf16(text, map, 5, 0)), ",")
    # Whitespace at the start yields an empty range at a valid boundary.
    assert_equal(word_range_from_utf16(text, map, 6, 0), (6, 6))


def test_next_word_range_walks_unicode_words() raises:
    var text = "  hello, world's café! "
    var cur = 0
    var words = List[String]()
    while True:
        var r = next_word_range(text, cur)
        if not r:
            break
        var rr = r.value()
        words.append(_sub(text, rr))
        cur = rr[1]
    assert_equal(len(words), 5)
    assert_equal(words[0], "hello")
    assert_equal(words[1], ",")
    assert_equal(words[2], "world's")
    assert_equal(words[3], "café")
    assert_equal(words[4], "!")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
