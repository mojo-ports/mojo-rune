# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_edit_text_hash import edit_text_hash
from rune_text_types.tt_edit_stream_hash import TextHasher


def _stream_hash(text: String, chunk: Int) -> UInt64:
    var bytes = text.as_bytes()
    var hasher = TextHasher.new()
    var at = 0
    while at < len(bytes):
        var end = min(at + chunk, len(bytes))
        hasher.update(bytes[at:end])
        at = end
    return hasher.finish()


def test_streaming_hash_matches_one_shot_for_chunk_boundaries() raises:
    for text in ["", "x", "abc", "a" * 31, "b" * 32, "c" * 33, "a fairly long edit string that crosses multiple blocks", "preedit 猫🙂"]:
        var expected = edit_text_hash(text)
        for chunk in [1, 3, 7, 16, 31, 32, 33, 64]:
            assert_equal(_stream_hash(text, chunk), expected)


def test_copying_prefix_state_allows_independent_tails() raises:
    var prefix = String("shared preedit prefix:")
    var base = TextHasher.new()
    base.update_text(prefix)
    var left = base
    var right = base
    left.update_text(" left tail")
    right.update_text(" right tail")
    assert_equal(left.finish(), edit_text_hash(prefix + " left tail"))
    assert_equal(right.finish(), edit_text_hash(prefix + " right tail"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
