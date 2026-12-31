# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/macos/uti.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.clipboard.macos.uti import (
    custom_format_key, custom_format_to_uti, is_non_utf8_text_plain, is_valid_apple_uti, uti_to_mime,
)


def test_reverse_dns_utis_pass_through_verbatim() raises:
    assert_true(is_valid_apple_uti("com.example.rune-offered-only"))
    assert_true(is_valid_apple_uti("org.nspasteboard.TransientType"))
    assert_equal(custom_format_key("  com.example.rune  ").value(), "com.example.rune")
    assert_false(Bool(custom_format_key("no-dots")))
    assert_false(Bool(custom_format_key("com..example")))
    assert_false(Bool(custom_format_key("com.exa_mple")))


def test_mime_formats_lowercase_and_drop_parameters() raises:
    assert_equal(custom_format_key("Application/X-Rune; charset=UTF-8").value(), "application/x-rune")
    assert_false(Bool(custom_format_key("bad type/x")))
    assert_false(Bool(custom_format_key("a/b/c")))
    assert_false(Bool(custom_format_key("text/plain;charset=iso-8859-1")))
    assert_true(is_non_utf8_text_plain("text/plain;charset=utf-16"))
    assert_false(is_non_utf8_text_plain("text/plain;charset=utf-8"))


def test_reverse_dns_utis_are_not_looked_up() raises:
    assert_equal(custom_format_to_uti("  com.example.rune  ").value(), "com.example.rune")


def test_unregistered_mime_gets_a_dynamic_uti_that_maps_back() raises:
    var uti = custom_format_to_uti("Application/X-Rune; charset=UTF-8")
    assert_true(Bool(uti))
    assert_true(uti.value().startswith("dyn."), uti.value())
    assert_equal(uti_to_mime(uti.value()), "application/x-rune")


def test_registered_mime_maps_to_its_standard_uti() raises:
    assert_equal(uti_to_mime("public.png"), "image/png")
    assert_equal(uti_to_mime("public.html"), "text/html")
    assert_equal(uti_to_mime("com.example.custom"), "com.example.custom")


def test_invalid_mime_has_no_uti() raises:
    assert_false(Bool(custom_format_to_uti("bad type/x")))
    assert_false(Bool(custom_format_to_uti("text/plain;charset=utf-16")))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
