# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_edit_hint_certify import certify_edit_hint_shape
from rune_text_types.tt_edit_hint_records import DisplaySplice, EditHintRecord


def test_certifies_only_matching_snapshot_and_content_hash() raises:
    var hint = EditHintRecord(10, 20, 3, 4, 111, None, None, None, None)
    var certified = certify_edit_hint_shape(hint, UInt(10), UInt(20), UInt64(111), UInt64(999))
    assert_true(Bool(certified.certified_shape_key))
    assert_equal(certified.certified_shape_key.value(), UInt64(999))
    assert_false(Bool(certify_edit_hint_shape(hint, UInt(11), UInt(20), UInt64(111), UInt64(9)).certified_shape_key))
    assert_false(Bool(certify_edit_hint_shape(hint, UInt(10), UInt(21), UInt64(111), UInt64(9)).certified_shape_key))
    assert_false(Bool(certify_edit_hint_shape(hint, UInt(10), UInt(20), UInt64(112), UInt64(9)).certified_shape_key))


def test_certification_uses_preedit_display_hash() raises:
    var hint = EditHintRecord(5, 9, 3, 4, 111, Optional(DisplaySplice(222, 2, 1, 3)), None, None, None)
    var certified = certify_edit_hint_shape(hint, UInt(5), UInt(9), UInt64(222), UInt64(77))
    assert_true(Bool(certified.certified_shape_key))
    var wrong_committed_hash = certify_edit_hint_shape(hint, UInt(5), UInt(9), UInt64(111), UInt64(77))
    assert_false(Bool(wrong_committed_hash.certified_shape_key))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
