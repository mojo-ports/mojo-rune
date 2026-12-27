# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_owned_icon_size import owned_icon_approx_bytes


def test_owned_icon_estimate_includes_metadata_and_utf8_bytes() raises:
    assert_equal(owned_icon_approx_bytes("", ""), UInt(56))
    assert_equal(owned_icon_approx_bytes("star", "<path/>"), UInt(67))
    assert_equal(owned_icon_approx_bytes("猫", "🌙"), UInt(63))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
