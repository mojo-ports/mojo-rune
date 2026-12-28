# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/android/select.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_android_cjk_bucket import android_cjk_bucket_cases
from rune_text_fonts.sysfont_android_cjk_bucket import android_tag_matches_cjk_bucket


def test_android_cjk_bucket_matching_matches_rust() raises:
    for lang, script, region, bucket, expected in android_cjk_bucket_cases():
        assert_equal(android_tag_matches_cjk_bucket(lang, script, region, bucket), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
