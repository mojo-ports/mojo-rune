# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/split/prefetch_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 4 upstream prefetch tests. The policy mutex and reset guard are dropped: the policy is an explicit
`IdlePrefetchSettings` value, so no test can leak state into another one."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune.split.loader import ChunkState, SplitEffect, SplitLoader, EFFECT_START_FETCH
from rune.split.prefetch import (
    IdlePrefetchPolicy,
    IdlePrefetchQueue,
    IdlePrefetchSettings,
    chunk_state,
    is_chunk_loaded,
    manifest_chunks,
    prefetch,
    prefetch_idle,
    prefetch_idle_cancel,
    prefetch_idle_with_policy,
    should_skip_idle_prefetch,
)


comptime MAIN_BUILD: String = "0123456789abcdef"


def _opt(s: String) -> Optional[String]:
    return Optional[String](s)


def test_should_skip_idle_prefetch_respects_save_data_and_slow_effective_types() raises:
    assert_true(IdlePrefetchSettings().policy() == IdlePrefetchPolicy.respect_save_data())

    # Default policy skips when Save-Data is enabled regardless of effectiveType.
    assert_true(should_skip_idle_prefetch(IdlePrefetchPolicy.respect_save_data(), True, Optional[String]()))
    assert_true(should_skip_idle_prefetch(IdlePrefetchPolicy.respect_save_data(), True, _opt("4g")))

    # Default policy skips trimmed ASCII case-insensitive "2g" and "slow-2g".
    var slow = List[String]()
    slow.append("2g")
    slow.append("2G")
    slow.append(" 2g ")
    slow.append("slow-2g")
    slow.append("SLOW-2G")
    slow.append("\tSlow-2G\n")
    for s in slow:
        assert_true(should_skip_idle_prefetch(IdlePrefetchPolicy.respect_save_data(), False, _opt(s)))

    # Fast or unknown effectiveType without Save-Data proceeds.
    assert_false(should_skip_idle_prefetch(IdlePrefetchPolicy.respect_save_data(), False, Optional[String]()))
    var ok = List[String]()
    ok.append("")
    ok.append("   ")
    ok.append("3g")
    ok.append("4g")
    ok.append("5g")
    ok.append("2g-fast")
    for s in ok:
        assert_false(should_skip_idle_prefetch(IdlePrefetchPolicy.respect_save_data(), False, _opt(s)))

    # The Always policy never skips, whatever the hints.
    assert_false(should_skip_idle_prefetch(IdlePrefetchPolicy.always(), True, _opt("slow-2g")))
    assert_false(should_skip_idle_prefetch(IdlePrefetchPolicy.always(), True, _opt("2g")))
    assert_false(should_skip_idle_prefetch(IdlePrefetchPolicy.always(), False, Optional[String]()))


def test_idle_prefetch_queue_remove_preserves_fifo_order_and_allows_reenqueue() raises:
    var loader = SplitLoader(MAIN_BUILD)
    var queue = IdlePrefetchQueue()

    var four = List[String]()
    four.append("alpha")
    four.append("beta")
    four.append("gamma")
    four.append("delta")
    assert_equal(queue.enqueue_all(four, loader), 4)
    assert_false(queue.remove("missing"))
    assert_true(queue.remove("beta"))
    assert_false(queue.contains("beta"))
    assert_false(queue.remove("beta"))
    assert_equal(queue.len(), 3)

    # Removing "beta" keeps the order of the others.
    assert_equal(queue.pop_next(loader).value(), "alpha")
    # Re-enqueuing a removed chunk puts it at the tail.
    assert_true(queue.enqueue("beta", loader))
    assert_equal(queue.pop_next(loader).value(), "gamma")
    assert_equal(queue.pop_next(loader).value(), "delta")
    assert_equal(queue.pop_next(loader).value(), "beta")
    assert_true(queue.is_empty())

    # Clear removes every pending entry.
    var two = List[String]()
    two.append("one")
    two.append("two")
    assert_equal(queue.enqueue_all(two, loader), 2)
    queue.clear()
    assert_true(queue.is_empty())
    assert_false(queue.contains("one"))
    assert_false(Bool(queue.pop_next(loader)))

    # A loaded chunk cannot be enqueued, even after removal or clear.
    var fx = loader.prefetch("done", 0.0)
    var attempt = fx.items[0].attempt
    assert_equal(fx.items[0].kind, EFFECT_START_FETCH)
    _ = loader.complete("done", attempt, MAIN_BUILD)
    assert_true(loader.state("done") == ChunkState.loaded())
    assert_false(queue.enqueue("done", loader))


def test_idle_prefetch_settings_getter_setter_and_native_helpers() raises:
    var settings = IdlePrefetchSettings()
    assert_true(settings.policy() == IdlePrefetchPolicy.respect_save_data())
    settings.set_policy(IdlePrefetchPolicy.always())
    assert_true(settings.policy() == IdlePrefetchPolicy.always())
    settings.set_policy(IdlePrefetchPolicy.respect_save_data())
    assert_true(settings.policy() == IdlePrefetchPolicy.respect_save_data())

    # Native targets: the prefetch calls are no-ops and the manifest is empty.
    prefetch("inspector")
    prefetch_idle()
    var names = List[String]()
    names.append("inspector")
    names.append("charts")
    prefetch_idle_with_policy(names.copy(), IdlePrefetchPolicy.respect_save_data())
    prefetch_idle_with_policy(names, IdlePrefetchPolicy.always())
    prefetch_idle_cancel()
    assert_equal(len(manifest_chunks()), 0)
    assert_true(chunk_state("") == ChunkState.unloaded())
    assert_false(is_chunk_loaded(""))
    assert_true(chunk_state("inspector") == ChunkState.loaded())
    assert_true(is_chunk_loaded("inspector"))


def test_idle_prefetch_queue_preserves_per_chunk_policy_and_promotes_only_same_chunk() raises:
    var loader = SplitLoader(MAIN_BUILD)
    var queue = IdlePrefetchQueue()

    # Chunk A goes in under RespectSaveData, then chunk B under Always.
    assert_true(queue.enqueue_with_policy("chunk_a", IdlePrefetchPolicy.respect_save_data(), loader))
    assert_true(queue.enqueue_with_policy("chunk_b", IdlePrefetchPolicy.always(), loader))
    assert_equal(queue.len(), 2)

    # Re-enqueuing chunk B with RespectSaveData must never downgrade its Always policy.
    assert_false(queue.enqueue_with_policy("chunk_b", IdlePrefetchPolicy.respect_save_data(), loader))

    # Under Save-Data, chunk A is skipped while chunk B still drains.
    assert_equal(queue.pop_next_eligible(loader, True, _opt("4g")).value(), "chunk_b")
    assert_false(Bool(queue.pop_next_eligible(loader, True, _opt("4g"))))
    assert_true(queue.is_empty())

    # Re-enqueuing the same chunk with Always promotes that entry in place, without touching its siblings.
    var three = List[String]()
    three.append("first")
    three.append("second")
    three.append("third")
    assert_equal(queue.enqueue_all_with_policy(three, IdlePrefetchPolicy.respect_save_data(), loader), 3)
    assert_false(queue.enqueue_with_policy("first", IdlePrefetchPolicy.always(), loader))
    assert_equal(queue.len(), 3)

    # Per-entry policies and FIFO order.
    var e1 = queue.pop_next_with_policy(loader).value().copy()
    assert_equal(e1.chunk, "first")
    assert_true(e1.policy == IdlePrefetchPolicy.always())
    var e2 = queue.pop_next_with_policy(loader).value().copy()
    assert_equal(e2.chunk, "second")
    assert_true(e2.policy == IdlePrefetchPolicy.respect_save_data())
    # On slow-2g, the remaining "third" (RespectSaveData) is skipped.
    assert_false(Bool(queue.pop_next_eligible(loader, False, _opt("slow-2g"))))
    assert_true(queue.is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
