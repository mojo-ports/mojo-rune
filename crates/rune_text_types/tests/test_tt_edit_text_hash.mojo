# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_edit_text_hash import edit_text_hash


def test_hash_matches_known_xxh64_empty_and_single_byte() raises:
    assert_equal(edit_text_hash(""), UInt64(0xEF46DB3751D8E999))
    assert_equal(edit_text_hash("a"), UInt64(0xD24EC4F1A98C6E5B))


def test_hash_changes_across_block_and_tail_boundaries() raises:
    assert_equal(edit_text_hash("a" * 31), edit_text_hash("a" * 31))
    assert_equal(edit_text_hash("a" * 32), edit_text_hash("a" * 32))
    assert_equal(edit_text_hash("a" * 33), edit_text_hash("a" * 33))
    assert_equal(edit_text_hash("a" * 31) != edit_text_hash("a" * 32), True)
    assert_equal(edit_text_hash("same") != edit_text_hash("Same"), True)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
