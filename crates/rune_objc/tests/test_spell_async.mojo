# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The macOS async spell path (step 83's `request_misspelled` / `drain_async`).

Upstream has no unit test for this path (it needs AppKit's spell service); these tests check
the helpers and run one real request through `AppleSpell.service` on the main thread.
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.cf.sys import kCFRunLoopDefaultMode
from rune_objc.cf.values import CFRunLoop
from rune_objc.spell_async import (
    SpellAsyncState, SpellRange, SpellReplyQueue, common_prefix_len, drain_async,
    preserved_prefix_ranges, request_misspelled, utf16_to_byte_map,
)


def test_utf16_map_and_prefix_helpers() raises:
    var m = utf16_to_byte_map("aé😀b")
    # a: 1 unit, é: 1 unit (2 bytes), 😀: 2 units (4 bytes), b, end.
    assert_equal(len(m), 6)
    assert_equal(m[0], 0)
    assert_equal(m[1], 1)
    assert_equal(m[2], 3)
    assert_equal(m[3], 3)
    assert_equal(m[4], 7)
    assert_equal(m[5], 8)
    assert_equal(common_prefix_len("héllo", "hélp"), 4)
    assert_equal(common_prefix_len("abc", "xbc"), 0)
    var last: List[SpellRange] = [SpellRange(0, 4), SpellRange(5, 9)]
    var kept = preserved_prefix_ranges("Helo wrld", last, "Helo wrldx")
    # `wrld` is now followed by `x`, so only `Helo` stays.
    assert_equal(len(kept), 1)
    assert_true(kept[0] == SpellRange(0, 4))
    assert_equal(len(preserved_prefix_ranges("", last, "Helo")), 0)


def _wait(queue: SpellReplyQueue) -> Bool:
    for _ in range(100):
        if queue.has_done():
            return True
        _ = CFRunLoop.run_in_mode(kCFRunLoopDefaultMode(), 0.1, True)
    return queue.has_done()


def test_request_then_drain_through_appkit() raises:
    var queue = SpellReplyQueue()
    var state = SpellAsyncState()
    var text = "Helo wrld, this is fine"
    var first = request_misspelled(queue, state, 1, 7, text)
    assert_equal(len(first), 0)
    # A second request for the same key while in flight does not dispatch again.
    _ = request_misspelled(queue, state, 1, 7, text)
    assert_true(_wait(queue), "AppKit spell service did not answer within 10 s")
    var replies = drain_async(queue, state, 7)
    assert_equal(len(replies), 1)
    assert_equal(replies[0].key, 1)
    assert_equal(len(replies[0].ranges), 2)
    assert_true(replies[0].ranges[0] == SpellRange(0, 4))
    assert_true(replies[0].ranges[1] == SpellRange(5, 9))
    assert_true(state.last_had_marks)
    assert_equal(queue.arrivals(), 1)
    assert_false(queue.has_done())

    # Non-ASCII text: UTF-16 ranges map back to byte ranges.
    var accented = "café wrld"
    _ = request_misspelled(queue, state, 2, 7, accented)
    assert_true(_wait(queue), "AppKit spell service did not answer within 10 s")
    var r2 = drain_async(queue, state, 7)
    assert_equal(len(r2), 1)
    assert_equal(len(r2[0].ranges), 1)
    assert_true(r2[0].ranges[0] == SpellRange(6, 10))

    # Typing after the text keeps the earlier misspelling as the immediate fallback.
    var kept = request_misspelled(queue, state, 3, 7, "café wrld and mor")
    assert_equal(len(kept), 1)
    assert_true(kept[0] == SpellRange(6, 10))
    assert_true(_wait(queue))
    # A reply from an older generation is dropped.
    assert_equal(len(drain_async(queue, state, 8)), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
