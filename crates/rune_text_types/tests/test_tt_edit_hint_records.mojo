# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_edit_hint_records import DisplaySplice, EditHintRecord, EditSplice


def test_edit_and_preedit_records_preserve_payloads() raises:
    var edit = EditSplice(10, 11, 101, 202, 3, 2, 4)
    assert_equal(edit.prev_rev, UInt64(10))
    assert_equal(edit.at, UInt32(3))
    assert_equal(edit.removed, UInt32(2))
    assert_equal(edit.inserted, UInt32(4))
    var display = DisplaySplice(303, 1, 0, 5)
    assert_equal(display.display_hash, UInt64(303))
    assert_equal(display.inserted, UInt32(5))


def test_hint_uses_preedit_hash_when_present() raises:
    var committed = EditHintRecord(7, 20, 3, 4, 111, None, None, None, None)
    assert_equal(committed.content_hash(), UInt64(111))
    var preedit = EditHintRecord(
        7, 20, 3, 4, 111, Optional(DisplaySplice(222, 2, 1, 3)), None, None, None,
    )
    assert_equal(preedit.content_hash(), UInt64(222))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
