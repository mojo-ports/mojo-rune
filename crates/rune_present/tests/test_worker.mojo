# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/worker_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The thread-identity/sleep tests (jobs_run_off_the_callers_thread..., run_returns_before_its_job_finishes,
# dropping_the_worker_finishes_the_job_in_flight) are covered by the walk below in the deterministic model.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.worker import *


struct Old(Copyable):
    """Transcription of the replaced fields: `jobs: Option<Sender>`, `in_flight: bool`."""
    var jobs_open: Bool
    var in_flight: Bool
    var job_id: Int
    var job_panics: Bool
    var log_id: List[Int]
    var log_on_caller: List[Bool]

    def __init__(out self):
        self.jobs_open = True
        self.in_flight = False
        self.job_id = 0
        self.job_panics = False
        self.log_id = List[Int]()
        self.log_on_caller = List[Bool]()

    def _job(mut self, id: Int, panics: Bool, on_caller: Bool) -> Optional[Int]:
        self.log_id.append(id)
        self.log_on_caller.append(on_caller)
        return Optional[Int](id) if panics else Optional[Int]()

    def run(mut self, id: Int, panics: Bool) -> Optional[Int]:
        var p = self.wait()
        if p:
            return p
        if not self.jobs_open:
            return self._job(id, panics, True)
        self.job_id = id
        self.job_panics = panics
        self.in_flight = True
        return Optional[Int]()

    def wait(mut self) -> Optional[Int]:
        if not self.in_flight:
            return Optional[Int]()
        self.in_flight = False
        var r = self._job(self.job_id, self.job_panics, False)
        if r:
            self.jobs_open = False
            return r
        return Optional[Int]()

    def drop_(mut self) -> Optional[Int]:
        var p = Optional[Int]()
        if self.in_flight:
            p = self.wait()
        self.jobs_open = False
        return p


def oeq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if a:
        return a.value() == b.value()
    return True


def logs_eq(w: PresentWorker, o: Old) -> Bool:
    return w.log_id == o.log_id and w.log_on_caller == o.log_on_caller


def walk(events: List[Int]) raises:
    var nw = PresentWorker.spawn()
    var old = Old()
    for id in range(len(events)):
        var ev = events[id]
        var n: Optional[Int]
        var o: Optional[Int]
        if ev == 0 or ev == 1:
            n = nw.run(id, ev == 1)
            o = old.run(id, ev == 1)
        else:
            n = nw.wait()
            o = old.wait()
        assert_true(oeq(n, o))
        if ev == 2:
            assert_true(logs_eq(nw, old))
    assert_true(oeq(nw.drop_worker(), old.drop_()))
    assert_true(logs_eq(nw, old))


def test_every_sequence_of_jobs_and_waits_runs_as_the_old_worker_did() raises:
    var total = 0
    for length in range(0, 7):
        var count = 1
        for _ in range(length):
            count *= 3
        for n0 in range(count):
            var seq = List[Int]()
            var n = n0
            for _ in range(length):
                seq.append(n % 3)
                n //= 3
            walk(seq)
            total += 1
    assert_equal(total, 1093)


def test_the_state_holds_the_sender_only_while_jobs_go_to_the_thread() raises:
    var state = W_IDLE
    assert_false(step(state, EV_WAIT))
    assert_false(step(state, EV_SENT))
    assert_equal(state, W_BUSY)
    assert_true(step(state, EV_WAIT))
    assert_equal(state, W_IDLE)
    _ = step(state, EV_PANICKED)
    assert_equal(state, W_INLINE)
    assert_false(step(state, EV_SENT))
    assert_false(step(state, EV_WAIT))
    assert_equal(state, W_INLINE)


def test_is_busy_and_is_inline_track_offloaded_and_panicked_states() raises:
    var w = PresentWorker.spawn()
    assert_false(w.is_busy())
    assert_false(w.is_inline())
    _ = w.run(1)
    assert_true(w.is_busy())
    assert_false(w.is_inline())
    assert_false(Bool(w.wait()))
    assert_false(w.is_busy())
    assert_false(w.is_inline())
    _ = w.run(2, True)
    var caught = w.wait()
    assert_true(Bool(caught) and caught.value() == 2)
    assert_false(w.is_busy())
    assert_true(w.is_inline())
    _ = w.run(3)
    _ = w.wait()
    assert_true(w.log_id[len(w.log_id) - 1] == 3 and w.log_on_caller[len(w.log_id) - 1])


def test_jobs_run_in_order_and_wait_sees_them_done() raises:
    var w = PresentWorker.spawn()
    for i in range(4):
        _ = w.run(i)
    _ = w.wait()
    assert_equal(len(w.log_id), 4)
    for i in range(4):
        assert_equal(w.log_id[i], i)
        assert_false(w.log_on_caller[i])


def test_dropping_the_worker_finishes_the_job_in_flight() raises:
    var w = PresentWorker.spawn()
    _ = w.run(7)
    assert_equal(len(w.log_id), 0)
    _ = w.drop_worker()
    assert_equal(len(w.log_id), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
