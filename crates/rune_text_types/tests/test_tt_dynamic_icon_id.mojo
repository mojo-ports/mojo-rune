# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_dynamic_icon_id import DynamicIconId


def test_raw_id_requires_nonzero_generation() raises:
    assert_false(Bool(DynamicIconId.from_raw(UInt32(4), UInt64(0))))
    var id = DynamicIconId.from_raw(UInt32(4), UInt64(9))
    assert_true(Bool(id))
    assert_equal(id.value().slot(), UInt32(4))
    assert_equal(id.value().generation(), UInt64(9))


def test_slot_reuse_is_fenced_by_generation() raises:
    var first = DynamicIconId.from_raw(UInt32(2), UInt64(11)).value()
    var reused = DynamicIconId.from_raw(UInt32(2), UInt64(12)).value()
    var same = DynamicIconId.from_raw(UInt32(2), UInt64(11)).value()
    assert_true(first == same)
    assert_false(first == reused)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
