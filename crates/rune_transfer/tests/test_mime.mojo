# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/mime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.mime import apple_uti_to_mime, charset, is_plain_text, match_offered


def test_apple_uti_to_mime() raises:
    assert_equal(apple_uti_to_mime("public.utf8-plain-text"), "text/plain;charset=utf-8")
    assert_equal(apple_uti_to_mime("public.html"), "text/html")
    assert_equal(apple_uti_to_mime("public.jpeg"), "image/png")
    assert_equal(apple_uti_to_mime("public.file-url"), "text/uri-list")
    assert_equal(apple_uti_to_mime("public.url"), "text/uri-list")
    assert_equal(apple_uti_to_mime("com.example.custom"), "com.example.custom")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_charset() raises:
    assert_equal(charset("text/plain; name=\"a;b\"; charset=\"UTF-8\"").value(), "UTF-8")
    assert_true(is_plain_text(" TEXT "))
    assert_true(is_plain_text("text/plain; format=flowed"))
    assert_false(is_plain_text("text/plain; charset=utf-16"))


def test_matching_order() raises:
    var offered: List[String] = ["STRING", "text/plain; charset=UTF-8", "TEXT"]
    assert_equal(match_offered(offered, "TEXT").value(), "TEXT")
    assert_equal(match_offered(offered, "text/plain").value(), "text/plain; charset=UTF-8")
    assert_false(Bool(match_offered(offered, "text/html")))
