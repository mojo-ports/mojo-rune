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
# - a_handler_that_installs_another_completes_and_installs_it (tests.rs, step 124.5): ported. As
#   upstream, the first click runs on a rune_thread thread and the test waits at most 10 s for it,
#   so a deadlock on the handler lock fails instead of hanging. On a timeout the thread is left
#   unjoined (upstream drops its JoinHandle the same way).
from std.testing import assert_true, assert_equal, assert_not_equal, TestSuite
from std.memory import ArcPointer
from rune_port_rt.dyn_fn import RcDynFn1Raises, DynFn1Raises
from std.memory.alloc import unsafe_alloc
from rune_thread.job import spawn_job
from rune_thread.sync import Condvar, Mutex
from rune_notify.dispatch import (
    PendingGenerations,
    PENDING_GENERATIONS_MAX,
    set_handler,
    deliver,
    deliver_or_buffer,
    take_pending,
)
from rune_notify.model import Click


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


def _reset():
    set_handler(None)
    _ = take_pending()


def test_deliver_without_handler_drops_click() raises:
    _reset()
    deliver(Click("n1", List[Tuple[String, String]]()))
    assert_equal(len(take_pending()), 0)


def test_deliver_or_buffer_buffers_then_delivers_to_installed_handler() raises:
    _reset()
    var hits = ArcPointer[Int](0)

    def on_click(click: Click) raises {var hits} -> None:
        hits[] = hits[] + 1

    deliver_or_buffer(Click("n1", List[Tuple[String, String]]()), None)
    deliver_or_buffer(Click("n2", List[Tuple[String, String]]()), None)
    var buffered = take_pending()
    assert_equal(len(buffered), 2)
    assert_equal(buffered[0].id, "n1")
    assert_equal(buffered[1].id, "n2")

    set_handler(RcDynFn1Raises[Click, NoneType](DynFn1Raises[Click, NoneType](on_click^)))
    deliver_or_buffer(Click("n3", List[Tuple[String, String]]()), None)
    deliver(Click("n4", List[Tuple[String, String]]()))
    assert_equal(hits[], 2)
    assert_equal(len(take_pending()), 0)
    _reset()


def test_deliver_or_buffer_dedup_key_drops_repeat() raises:
    _reset()
    deliver_or_buffer(Click("a", List[Tuple[String, String]]()), Optional[String]("k"))
    deliver_or_buffer(Click("a", List[Tuple[String, String]]()), Optional[String]("k"))
    assert_equal(len(take_pending()), 1)
    _reset()


struct _Signal(Movable):
    """One-shot flag the click thread sets when `deliver` returns (upstream `mpsc::channel`)."""

    var m: Mutex
    var cv: Condvar
    var sent: Bool  # guarded by m

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.sent = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.sent = move.sent


def _signal_at(addr: Int) -> Pointer[_Signal, MutUntrackedOrigin]:
    return Pointer[_Signal, MutUntrackedOrigin](unsafe_from_address=addr)


def test_a_handler_that_installs_another_completes_and_installs_it() raises:
    # deliver copies the handler out and drops the lock before calling it, so a handler that
    # installs a replacement does not deadlock, and the replacement takes the next click.
    _reset()
    var seen = ArcPointer[List[String]](List[String]())

    def install_recorder(click: Click) raises {var seen} -> None:
        def record(c: Click) raises {var seen} -> None:
            seen[].append(c.id)

        set_handler(RcDynFn1Raises[Click, NoneType](DynFn1Raises[Click, NoneType](record^)))

    set_handler(RcDynFn1Raises[Click, NoneType](DynFn1Raises[Click, NoneType](install_recorder^)))

    # A hang is the failure mode, so the click runs on a thread the test can time out on.
    var sig = unsafe_alloc[_Signal](1)
    sig.unsafe_write(_Signal())
    var addr = Int(sig)

    def click_thread() raises {var addr} -> Int:
        deliver(Click("n-1", List[Tuple[String, String]]()))
        var s = _signal_at(addr)
        s[].m.lock()
        s[].sent = True
        s[].cv.notify_all()
        s[].m.unlock()
        return 0

    var h = spawn_job(click_thread)
    var timed_out = False
    sig[].m.lock()
    while not sig[].sent:
        if sig[].cv.wait_timeout(sig[].m, 10_000_000_000):
            timed_out = not sig[].sent
            break
    sig[].m.unlock()
    assert_true(not timed_out, "deliver deadlocked on the handler lock")
    assert_true(h^.join().ok)
    sig.unsafe_deinit_pointee()
    sig.unsafe_free()

    deliver(Click("n-2", List[Tuple[String, String]]()))
    assert_equal(len(seen[]), 1)
    assert_equal(seen[][0], "n-2")
    _reset()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
