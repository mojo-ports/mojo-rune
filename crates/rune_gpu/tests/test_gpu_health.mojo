# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-gpu/src/health_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from std.os import abort

from rune_gpu.gpu_health import *
from rune_gpu.gpu_types import ErrorFilter, GpuError, PollError, PollStatus, PollType


def test_a_repeated_error_is_logged_once() raises:
    var log = ErrorLog()
    var error = String('[Invalid RenderPipeline "uber"] is invalid due to a previous error.')
    assert_true(log.note(error) == Note.First)
    for _ in range(300):
        assert_true(log.note(error) == Note.Quiet)


def test_different_errors_are_logged_until_the_limit() raises:
    var log = ErrorLog()
    var want = List[Note]()
    want.append(Note.First)
    want.append(Note.New)
    want.append(Note.New)
    want.append(Note.New)
    want.append(Note.Mute)
    want.append(Note.Quiet)
    want.append(Note.Quiet)
    want.append(Note.Quiet)
    for n in range(8):
        assert_true(log.note(String("error ") + String(n)) == want[n])
    assert_true(log.note("error 0") == Note.Quiet)


struct _Scopes(ScopeDriver):
    var stack: List[Tuple[UInt64, ErrorFilter]]
    var pushed: List[ErrorFilter]
    var popped: List[ErrorFilter]
    var next_id: UInt64
    var active_in_op: Int
    var ran: Bool

    def __init__(out self):
        self.stack = List[Tuple[UInt64, ErrorFilter]]()
        self.pushed = List[ErrorFilter]()
        self.popped = List[ErrorFilter]()
        self.next_id = 0
        self.active_in_op = 0
        self.ran = False

    def push(mut self, filter: ErrorFilter) -> UInt64:
        self.next_id += 1
        self.stack.append((self.next_id, filter))
        self.pushed.append(filter)
        return self.next_id

    def run_op(mut self):
        self.active_in_op = len(self.stack)
        self.ran = True

    def pop(mut self, scope_id: UInt64) -> Optional[GpuError]:
        var top = self.stack.pop()
        if top[0] != scope_id:
            abort("Mismatched pop_error_scope call: error scopes must be popped in reverse order")
        self.popped.append(top[1])
        match top[1]:
            case ErrorFilter.Internal:
                return Optional[GpuError](GpuError.Internal("i", "i"))
            case ErrorFilter.OutOfMemory:
                return Optional[GpuError](GpuError.OutOfMemory("m"))
            case ErrorFilter.Validation:
                return Optional[GpuError](GpuError.Validation("v", "v"))


def test_error_scopes_are_pushed_and_popped_in_strict_reverse_order_without_short_circuit() raises:
    var d = _Scopes()
    var errors = with_error_scopes_using(d)
    assert_true(d.ran)
    assert_equal(d.active_in_op, 3)
    assert_equal(len(d.stack), 0)
    assert_equal(len(d.pushed), 3)
    assert_true(d.pushed[0] == ErrorFilter.Validation and d.pushed[1] == ErrorFilter.OutOfMemory and d.pushed[2] == ErrorFilter.Internal)
    assert_true(d.popped[0] == ErrorFilter.Internal and d.popped[1] == ErrorFilter.OutOfMemory and d.popped[2] == ErrorFilter.Validation)
    assert_true(errors.internal.value().filter() == ErrorFilter.Internal)
    assert_true(errors.memory.value().filter() == ErrorFilter.OutOfMemory)
    assert_true(errors.validation.value().filter() == ErrorFilter.Validation)


struct _Cached(CacheDriver):
    """`cached_instance` test driver: `is_current` is `id != stale_id`-style, ids come from `next_id`."""
    var next_id: Int
    var stale_below: Int  # an instance is current when id != 1 && id >= stale_below handled by `stale_ids`
    var stale_ids: List[Int]
    var direct: Bool

    def __init__(out self, direct: Bool):
        self.next_id = 0
        self.stale_below = 0
        self.stale_ids = List[Int]()
        self.direct = direct

    def is_current(mut self, instance: Int) -> Bool:
        for s in self.stale_ids:
            if s == instance:
                return False
        return True

    def create(mut self, mut cache: InstanceCache) -> Created:
        self.next_id += 1
        return Created(self.next_id, self.direct)

    def current_gen(mut self, mut cache: InstanceCache) -> UInt64:
        return 0

    def release(mut self, mut cache: InstanceCache, instance: Int):
        pass


def test_cached_instance_reuses_current_and_replaces_stale_in_place() raises:
    var cache = InstanceCache()
    var d = _Cached(True)
    var first = cached_instance(cache, CacheKey(1, 0), False, d)
    assert_equal(first, 1)
    assert_equal(len(cache.entries), 1)
    var reused = cached_instance(cache, CacheKey(1, 0), False, d)
    assert_equal(reused, 1)
    assert_equal(d.next_id, 1)
    d.direct = False
    var non_direct = cached_instance(cache, CacheKey(1, 0), True, d)
    assert_equal(non_direct, 2)
    assert_equal(len(cache.entries), 2)
    d.direct = True
    d.stale_ids.append(1)
    var refreshed = cached_instance(cache, CacheKey(1, 0), False, d)
    assert_equal(refreshed, 3)
    assert_equal(len(cache.entries), 2)
    assert_true(cache.entries[0].key == CacheKey(1, 0) and cache.entries[0].is_direct and cache.entries[0].instance == 3)
    d.stale_ids = List[Int]()
    d.stale_ids.append(-1)
    var after = cached_instance(cache, CacheKey(1, 0), False, d)
    assert_equal(after, 3)
    assert_equal(d.next_id, 3)


struct _Unlocked(CacheDriver):
    """Tracks drops and asserts the lock state like the Rust `Tracked` instances do."""
    var created: Int
    var drops: Int
    var stale_ids: List[Int]
    var gen: UInt64
    var script: Int  # which scenario's create hook runs
    var violations: Int
    var reentered: Int
    var inner_ids: List[Int]
    var evicted_drops: Int

    def __init__(out self, script: Int):
        self.created = 0
        self.drops = 0
        self.stale_ids = List[Int]()
        self.gen = 0
        self.script = script
        self.violations = 0
        self.reentered = 0
        self.inner_ids = List[Int]()
        self.evicted_drops = 0

    def is_current(mut self, instance: Int) -> Bool:
        for s in self.stale_ids:
            if s == instance:
                return False
        return True

    def create(mut self, mut cache: InstanceCache) -> Created:
        if cache.locked:
            self.violations += 1  # "cache mutex must be released before calling create"
        self.created += 1
        if self.script == 3 and self.reentered == 0:
            # Re-entrant lookup/insert during create: the inner call wins and caches id 2.
            self.reentered = 1
            var inner_driver = _Inner(2)
            var id = cached_instance_unlocked(cache, CacheKey(2, 0), False, 0, inner_driver)
            self.inner_ids.append(id)
            return Created(3, False)
        if self.script == 5:
            # generation teardown while create runs: advance gen and evict display-bound entries.
            self.gen += 1
            var kept = List[CacheEntry]()
            for i in range(len(cache.entries)):
                if cache.entries[i].key.b != 0:
                    self.drops += 1  # evicted entry dropped unlocked
                else:
                    kept.append(cache.entries[i].copy())
            cache.entries = kept^
            return Created(10, False)
        return Created(self.created, False)

    def current_gen(mut self, mut cache: InstanceCache) -> UInt64:
        if not cache.locked:
            self.violations += 1  # "current_gen must be evaluated while the insertion mutex is held"
        return self.gen

    def release(mut self, mut cache: InstanceCache, instance: Int):
        if cache.locked:
            self.violations += 1  # "must not be dropped while the cache mutex is held"
        self.drops += 1


struct _Inner(CacheDriver):
    var id: Int

    def __init__(out self, id: Int):
        self.id = id

    def is_current(mut self, instance: Int) -> Bool:
        return True

    def create(mut self, mut cache: InstanceCache) -> Created:
        return Created(self.id, False)

    def current_gen(mut self, mut cache: InstanceCache) -> UInt64:
        return 0

    def release(mut self, mut cache: InstanceCache, instance: Int):
        pass


def test_cached_instance_unlocked_releases_lock_across_create_reentry_and_drop() raises:
    var cache = InstanceCache()
    var d = _Unlocked(1)
    # 1. Cold miss: create runs with the lock released.
    var first = cached_instance_unlocked(cache, CacheKey(1, 0), False, 0, d)
    assert_equal(first, 1)
    assert_equal(len(cache.entries), 1)
    # 2. Cache hit reuses the entry without create.
    var before = d.created
    var reused = cached_instance_unlocked(cache, CacheKey(1, 0), False, 0, d)
    assert_equal(reused, 1)
    assert_equal(d.created, before)
    # 3. Re-entrant insert during create: outer shares the winner, drops its redundant instance.
    d.script = 3
    var raced = cached_instance_unlocked(cache, CacheKey(2, 0), False, 0, d)
    assert_equal(raced, 2)
    assert_equal(d.inner_ids[0], 2)
    assert_equal(d.drops, 1)
    assert_equal(len(cache.entries), 2)
    # 4. Stale replacement updates in place and drops the retired entry outside the lock.
    d.script = 1
    d.stale_ids.append(1)
    var refreshed = cached_instance_unlocked(cache, CacheKey(1, 0), False, 0, d)
    assert_equal(len(cache.entries), 2)
    assert_equal(d.drops, 2)
    assert_true(refreshed != 1)
    # 5. Generation mismatch inside the insertion lock skips caching.
    d.gen = 2
    var uncached = cached_instance_unlocked(cache, CacheKey(3, 0), False, 1, d)
    assert_true(uncached > 0)
    assert_equal(len(cache.entries), 2)
    assert_equal(d.violations, 0)


def test_cached_instance_unlocked_skips_insert_when_generation_advances_during_create() raises:
    var cache = InstanceCache()
    cache.entries.append(CacheEntry(CacheKey(2, 1), False, 9))
    var d = _Unlocked(5)
    d.gen = 1
    var stale = cached_instance_unlocked(cache, CacheKey(1, 1), False, 1, d)
    assert_equal(stale, 10)
    assert_equal(d.drops, 1)  # evicted entry 9 dropped strictly outside the lock
    assert_equal(len(cache.entries), 0)
    assert_equal(d.violations, 0)


struct _Poll(PollTarget):
    var lost: Bool
    var lose_during: Bool
    var calls: Int
    var result_ok: Bool
    var status: PollStatus
    var timeout: Bool
    var panic_message: String

    def __init__(out self):
        self.lost = False
        self.lose_during = False
        self.calls = 0
        self.result_ok = True
        self.status = PollStatus.QueueEmpty
        self.timeout = False
        self.panic_message = String("")

    def is_removed(mut self) -> Bool:
        return self.lost

    def do_poll(mut self, kind: PollType) raises -> PollOutcome:
        self.calls += 1
        if self.lose_during:
            self.lost = True
        if len(self.panic_message.as_bytes()) != 0:
            raise Error(self.panic_message)
        if self.timeout:
            return PollOutcome(PollError.Timeout())
        return PollOutcome(self.status)


def test_poll_reports_loss_observed_before_or_during_poll() raises:
    var p = _Poll()
    p.lost = True
    var pre = poll_using(p, PollType.poll())
    assert_true(pre.is_lost())
    assert_equal(p.calls, 0)

    var mid = _Poll()
    mid.lose_during = True
    mid.status = PollStatus.WaitSucceeded
    assert_true(poll_using(mid, PollType.poll()).is_lost())

    var mid_err = _Poll()
    mid_err.lose_during = True
    mid_err.timeout = True
    assert_true(poll_using(mid_err, PollType.poll()).is_lost())

    var ok = _Poll()
    var r = poll_using(ok, PollType.poll())
    assert_true(r.ok and r.status == PollStatus.QueueEmpty)
    var to = _Poll()
    to.timeout = True
    var r2 = poll_using(to, PollType.poll())
    assert_false(r2.ok)
    assert_true(r2.failed == PollFailed.Wait(PollError.Timeout()))

    # A lost-device panic is `Lost`; any other panic goes on unwinding.
    var pan = _Poll()
    pan.panic_message = "Error in Device::poll: device lost"
    assert_true(poll_using(pan, PollType.poll()).is_lost())
    var other = _Poll()
    other.panic_message = "boom"
    var propagated = False
    try:
        _ = poll_using(other, PollType.poll())
    except:
        propagated = True
    assert_true(propagated)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
