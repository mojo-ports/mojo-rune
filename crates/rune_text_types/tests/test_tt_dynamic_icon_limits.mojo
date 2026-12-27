# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_dynamic_icon_limits import DynamicIconLimits


def test_dynamic_icon_default_limits() raises:
    var limits = DynamicIconLimits.default()
    assert_equal(limits.max_entries, UInt(512))
    assert_equal(limits.max_bytes, UInt(4 * 1024 * 1024))
    assert_equal(limits.shrink_min_capacity, UInt(32))
    var same = DynamicIconLimits(512, 4 * 1024 * 1024, 32)
    assert_equal(limits.max_entries, same.max_entries)
    assert_equal(limits.max_bytes, same.max_bytes)
    assert_equal(limits.shrink_min_capacity, same.shrink_min_capacity)


def test_custom_limits_keep_fields_independent() raises:
    var limits = DynamicIconLimits(1, 99, 0)
    assert_equal(limits.max_entries, UInt(1))
    assert_equal(limits.max_bytes, UInt(99))
    assert_equal(limits.shrink_min_capacity, UInt(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
