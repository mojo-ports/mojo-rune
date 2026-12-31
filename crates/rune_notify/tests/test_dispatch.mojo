# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Port status: 4 of 4 upstream `pending_generations_*` tests ported in full.
# - pending_generations_remove_cancels_inflight_post: ported.
# - pending_generations_newer_post_supersedes_earlier_for_same_id: ported.
# - pending_generations_post_after_remove_allows_new_while_old_stays_cancelled: ported.
# - pending_generations_stays_bounded_under_many_unique_and_repeated_ids: ported
#   (8 * PENDING_GENERATIONS_MAX unique posts, then 2048 repeated posts for one id).
# Upstream `PendingGenerations` is pure data with no threads or closures, so the tests need
# no platform FFI. The format! ids of the bounded test are built with String concatenation.
from std.testing import assert_true, assert_equal, assert_not_equal, TestSuite
from rune_notify.dispatch import PendingGenerations, PENDING_GENERATIONS_MAX


def test_pending_generations_remove_cancels_inflight_post() raises:
    var pending = PendingGenerations()
    var seq_a = pending.post("notif-a")
    var seq_b = pending.post("notif-b")
    assert_true(pending.is_current("notif-a", seq_a))
    assert_true(pending.is_current("notif-b", seq_b))

    pending.remove("notif-a")
    assert_true(not pending.is_current("notif-a", seq_a))
    assert_true(not pending.complete("notif-a", seq_a))
    assert_true(pending.is_current("notif-b", seq_b))
    assert_true(pending.complete("notif-b", seq_b))
    assert_equal(pending.len(), 0)


def test_pending_generations_newer_post_supersedes_earlier_for_same_id() raises:
    var pending = PendingGenerations()
    var seq1 = pending.post("notif-1")
    var seq2 = pending.post("notif-1")
    assert_not_equal(seq1, seq2)
    assert_true(not pending.is_current("notif-1", seq1))
    assert_true(pending.is_current("notif-1", seq2))

    # Stale callback #1 is rejected without disturbing #2.
    assert_true(not pending.complete("notif-1", seq1))
    assert_true(pending.is_current("notif-1", seq2))
    # Newer callback #2 is admitted once and then cleared.
    assert_true(pending.complete("notif-1", seq2))
    assert_true(not pending.is_current("notif-1", seq2))
    assert_true(not pending.complete("notif-1", seq2))
    assert_equal(pending.len(), 0)


def test_pending_generations_post_after_remove_allows_new_while_old_stays_cancelled() raises:
    var pending = PendingGenerations()
    var seq1 = pending.post("notif-repost")
    pending.remove("notif-repost")
    var seq3 = pending.post("notif-repost")

    assert_not_equal(seq1, seq3)
    assert_true(not pending.is_current("notif-repost", seq1))
    assert_true(not pending.complete("notif-repost", seq1))
    assert_true(pending.is_current("notif-repost", seq3))
    assert_true(pending.complete("notif-repost", seq3))
    assert_equal(pending.len(), 0)


def test_pending_generations_stays_bounded_under_many_unique_and_repeated_ids() raises:
    var pending = PendingGenerations()
    var total = PENDING_GENERATIONS_MAX * 8
    var ids = List[String]()
    var seqs = List[UInt64]()
    for i in range(total):
        var id = "unique-" + String(i)
        var seq = pending.post(id)
        ids.append(id)
        seqs.append(seq)
        assert_true(pending.len() <= PENDING_GENERATIONS_MAX)
    assert_equal(pending.len(), PENDING_GENERATIONS_MAX)

    var evicted = total - PENDING_GENERATIONS_MAX
    for i in range(evicted):
        assert_true(
            not pending.is_current(ids[i], seqs[i]),
            "evicted generation must not be current",
        )
    for i in range(evicted, total):
        assert_true(
            pending.is_current(ids[i], seqs[i]),
            "recent generation must stay current",
        )

    # Repeated posts for a single ID never grow the tracker past one entry.
    var single = PendingGenerations(4)
    var last: UInt64 = 0
    for _ in range(2048):
        last = single.post("same-id")
        assert_equal(single.len(), 1)
    assert_true(single.is_current("same-id", last))
    assert_true(single.complete("same-id", last))
    assert_equal(single.len(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
