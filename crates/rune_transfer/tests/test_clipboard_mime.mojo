# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/mime_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ported: all 5 upstream tests.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.clipboard.offer import ClipboardOffer
from rune_transfer.clipboard.mime import (
    MIME_HTML,
    MIME_PNG,
    MIME_RTF,
    MIME_TEXT_PLAIN,
    MIME_TEXT_UTF8,
    MIME_URI_LIST,
    UTI_URL,
    UTI_URL_NAME,
    apple_uti_to_mime,
    charset,
    is_plain_text,
    is_utf8_text_alias,
    match_offered,
)


def test_plain_text_aliases_are_one_set() raises:
    var aliases: List[String] = ["UTF8_STRING", "STRING", "TEXT", MIME_TEXT_UTF8, MIME_TEXT_PLAIN]
    for alias in aliases:
        assert_true(is_plain_text(alias), alias)
        assert_true(is_plain_text(alias.lower()), alias + " lowercased")
    assert_true(is_plain_text("text/plain; format=flowed"), "parameters without a charset stay text")
    assert_false(is_plain_text("text/plain; charset=iso-8859-1"))
    assert_false(is_plain_text("text/plain;charset=utf-16"))
    assert_false(is_plain_text("text/html"))
    assert_false(is_plain_text("image/png"))
    assert_false(is_plain_text("text/plainx"))


def test_charsets_follow_rfc_2045_spacing_and_quotes() raises:
    assert_equal(charset("text/plain;charset=utf-8").value(), "utf-8")
    assert_equal(charset("text/plain; charset = \"UTF-8\"").value(), "UTF-8")
    assert_equal(charset("text/plain;format=flowed; charset=utf-8").value(), "utf-8")
    assert_equal(charset("text/plain;charset=latin1").value(), "latin1")
    assert_false(Bool(charset("text/plain")))

    assert_false(Bool(charset("text/plain; note=\"a; charset=iso-8859-1; b\"")))
    assert_equal(
        charset("text/plain; note=\"a; charset=utf-8; b\"; charset=iso-8859-1").value(),
        "iso-8859-1",
    )
    assert_equal(
        charset("text/plain; note=\"a\\\"; charset=utf-8\"; charset=iso-8859-1").value(),
        "iso-8859-1",
    )
    assert_equal(charset("text/plain; note=\"a\\\\\"; charset=iso-8859-1").value(), "iso-8859-1")
    assert_equal(charset("text/plain; note=\"a;b\"; charset=\"utf-8\"").value(), "utf-8")
    assert_equal(charset("text/plain; charset=\"utf-8;extra\"").value(), "utf-8;extra")

    assert_true(is_plain_text("text/plain; note=\"a; charset=iso-8859-1\""))
    assert_false(is_plain_text("text/plain; note=\"a; charset=utf-8\"; charset=iso-8859-1"))
    assert_true(is_utf8_text_alias(MIME_TEXT_UTF8))
    assert_true(is_utf8_text_alias("text/plain; charset=\"utf-8\""))
    assert_false(is_utf8_text_alias("text/plain;charset=utf-16"))
    assert_false(is_utf8_text_alias("UTF8_STRING"))


def test_matching_prefers_exact_then_utf8_then_alias_order() raises:
    var offered: List[String] = ["STRING", "UTF8_STRING", MIME_TEXT_UTF8]
    assert_equal(match_offered(offered, "STRING").value(), "STRING")
    assert_equal(match_offered(offered, MIME_TEXT_PLAIN).value(), MIME_TEXT_UTF8)
    var two: List[String] = ["STRING", "UTF8_STRING"]
    assert_equal(match_offered(two, "TEXT").value(), "UTF8_STRING")
    var plain_only: List[String] = ["text/plain"]
    assert_equal(match_offered(plain_only, MIME_TEXT_UTF8).value(), "text/plain")
    var png_only: List[String] = ["image/png"]
    assert_false(Bool(match_offered(png_only, MIME_TEXT_UTF8)))
    var app: List[String] = ["x/app"]
    assert_equal(match_offered(app, "x/app").value(), "x/app")
    var other: List[String] = ["x/app"]
    assert_false(Bool(match_offered(other, "y/app")))
    # A charset-less parameterized `text/plain` is plain text for both entry points.
    var flowed: List[String] = ["text/plain; format=flowed"]
    assert_equal(match_offered(flowed, MIME_TEXT_UTF8).value(), "text/plain; format=flowed")
    var utf16: List[String] = ["text/plain;charset=utf-16"]
    assert_false(Bool(match_offered(utf16, MIME_TEXT_UTF8)))
    var spellings: List[String] = ["UTF8_STRING", "STRING", "TEXT", MIME_TEXT_PLAIN, "text/plain; format=flowed"]
    for mime in spellings:
        assert_true(is_plain_text(mime), mime)
        var one: List[String] = [mime]
        assert_equal(match_offered(one, MIME_TEXT_UTF8).value(), mime)


def test_offers_resolve_the_plain_text_spellings_this_module_accepts() raises:
    # `ClipboardOffer.mime` rejects whitespace, so a parameterized offer is quote-only.
    var spellings: List[String] = [
        "UTF8_STRING", "STRING", "TEXT", MIME_TEXT_PLAIN, "text/plain;charset=\"utf-8\""
    ]
    for mime in spellings:
        var hello = List[UInt8]()
        hello.extend("hello".as_bytes())
        var offer = ClipboardOffer().mime(mime, hello^)
        var resolved = offer.resolve(MIME_TEXT_UTF8)
        assert_true(Bool(resolved), mime)
        assert_equal(String(unsafe_from_utf8=Span(resolved.value())), "hello", mime)
        var content = offer.to_content()
        assert_equal(content.text(), "hello", mime)
        assert_false(Bool(content.custom_type(mime)), mime + " is a standard form, not custom")
    # A non-UTF-8 charset is neither plain text nor resolvable as it.
    var latin = List[UInt8]()
    latin.extend("caf\xe9".as_bytes())
    var offer = ClipboardOffer().mime("text/plain;charset=iso-8859-1", latin^)
    assert_false(Bool(offer.resolve(MIME_TEXT_UTF8)))
    assert_true(Bool(offer.to_content().custom_type("text/plain;charset=iso-8859-1")))


def test_apple_uti_to_mime_maps_urls_files_and_standard_types() raises:
    assert_equal(apple_uti_to_mime(UTI_URL), MIME_URI_LIST)
    assert_equal(apple_uti_to_mime("public.file-url"), MIME_URI_LIST)
    assert_equal(apple_uti_to_mime("public.utf8-plain-text"), MIME_TEXT_UTF8)
    assert_equal(apple_uti_to_mime("public.plain-text"), MIME_TEXT_UTF8)
    assert_equal(apple_uti_to_mime("public.html"), MIME_HTML)
    assert_equal(apple_uti_to_mime("public.rtf"), MIME_RTF)
    assert_equal(apple_uti_to_mime("public.png"), MIME_PNG)
    assert_equal(apple_uti_to_mime("public.tiff"), MIME_PNG)
    assert_equal(apple_uti_to_mime(UTI_URL_NAME), UTI_URL_NAME)
    assert_equal(apple_uti_to_mime("com.example.custom"), "com.example.custom")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
