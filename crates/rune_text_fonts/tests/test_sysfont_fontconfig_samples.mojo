# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/fontconfig_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_locale import Script
from rune_text_fonts.sysfont_fontconfig_samples import (
    _SCRIPT_SAMPLE_TAGS,
    preferred_otlayout_tag,
    script_sample,
)


def test_packed_samples_are_sorted_and_nonempty() raises:
    var bytes = _SCRIPT_SAMPLE_TAGS.as_bytes()
    assert_equal(len(bytes), 161 * 4)
    var size = 0
    var previous = Script.default()
    for i in range(0, len(bytes), 4):
        var current = Script.from_bytes(ByteTag(bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]))
        assert_true(previous < current)
        var sample = script_sample(current)
        assert_true(Bool(sample))
        assert_true(sample.value().byte_length() > 0)
        size += sample.value().byte_length()
        previous = current
    assert_equal(size, 2584)


def test_representative_scripts_and_unknown_tags() raises:
    assert_equal(script_sample(Script.from_str("Adlm")).value(), "𞤀𞤁𞤂𞤃")
    assert_equal(script_sample(Script.from_str("Hang")).value(), "가")
    assert_equal(script_sample(Script.from_str("Latn")).value(), "abcdefgABCDEFG")
    assert_equal(script_sample(Script.from_str("Zanb")).value(), "𑨀𑨁𑨂𑨋")
    assert_false(Bool(script_sample(Script.from_str("Zzzz"))))
    assert_false(Bool(script_sample(Script.default())))
    assert_equal(preferred_otlayout_tag(Script.from_str("Arab")).value(), "arab")
    assert_false(Bool(preferred_otlayout_tag(Script.from_str("arab"))))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
