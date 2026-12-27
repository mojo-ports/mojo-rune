# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/{surface_stats_tests,surface_stats_walk_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: the poisoned-mutex test and the diagnostic-tap test (no shared mutex or diagnostic bus here).
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.machine import Effects
from rune_present.surface_stats import *
from rune_present.link_machine import LinkState

comptime S0: Int = 3_600_000_000_000


def sec(n: Int) -> Int:
    return n * 1_000_000_000


def test_rates_are_per_second_over_the_last_window_and_go_stale() raises:
    var start = S0
    var meter = SurfaceMeter("main", start)
    for _ in range(120):
        meter.redraw(True, start)
        meter.presented(start)
    for _ in range(3):
        meter.failed(SurfaceFailure.Timeout, start)
    meter.skipped(start)
    meter.turn(False, False, start)
    meter.turn(True, False, start)
    meter.set_pacing(Pacing.DisplayLink())
    assert_true(meter.stats.per_second == SurfaceCounts())
    assert_false(Bool(meter.tick(start + 1_000_000_000)))
    var stats = meter.stats.copy()
    assert_equal(stats.name, "main")
    assert_equal(stats.per_second.redraws, 120)
    assert_equal(stats.per_second.unpaced, 0)
    assert_equal(stats.per_second.presents, 120)
    assert_equal(stats.per_second.timeouts, 3)
    assert_equal(stats.per_second.failed(), 3)
    assert_equal(stats.per_second.skipped, 1)
    assert_equal(stats.per_second.turns, 2)
    assert_equal(stats.per_second.wakes, 1)
    assert_true(stats.pacing == Pacing.DisplayLink())
    assert_equal(stats.totals.presents, 120)
    for _ in range(60):
        meter.redraw(False, start)
        meter.presented(start)
    _ = meter.tick(start + 3_000_000_000)
    stats = meter.stats.copy()
    assert_equal(stats.per_second.redraws, 30)
    assert_equal(stats.per_second.unpaced, 30)
    assert_equal(stats.per_second.presents, 30)
    assert_equal(stats.totals.redraws, 180)
    assert_equal(stats.totals.presents, 180)
    assert_true(meter.totals() == stats.totals)
    var fresh = stats.aged(start + 4_000_000_000)
    assert_equal(fresh.per_second.presents, 30)
    var stale = stats.aged(start + 5_500_000_000)
    assert_true(stale.per_second == SurfaceCounts())
    assert_equal(stale.totals.presents, 180)


def test_totals_and_pacing_publish_at_once() raises:
    var start = S0
    var meter = SurfaceMeter("main", start)
    meter.set_pacing(Pacing.DisplayLink())
    assert_true(read(meter.stats, start).pacing == Pacing.DisplayLink())
    for _ in range(3):
        meter.redraw(True, start)
        meter.presented(start)
    meter.set_pacing(Pacing.Idle())
    var stats = read(meter.stats, start)
    assert_equal(stats.totals.redraws, 3)
    assert_equal(stats.totals.presents, 3)
    assert_true(stats.pacing == Pacing.Idle())
    assert_true(stats.per_second == SurfaceCounts())
    assert_true("totals 3 presents" in stats.summary())


def test_only_redraws_that_waited_for_nothing_are_unpaced() raises:
    var n = S0
    var meter = SurfaceMeter("main", n)
    meter.redraw(True, n)
    assert_equal(meter.totals().unpaced, 0)
    meter.waited()
    meter.redraw(False, n)
    assert_equal(meter.totals().unpaced, 0)
    meter.turn(True, True, n)
    meter.redraw(False, n)
    assert_equal(meter.totals().unpaced, 0)
    meter.turn(True, False, n)
    meter.redraw(False, n)
    assert_equal(meter.totals().unpaced, 1)
    meter.waited()
    meter.redraw(True, n)
    meter.redraw(False, n)
    assert_equal(meter.totals().unpaced, 2)


def spin_failed(mut meter: SurfaceMeter, n: Int, now: Int):
    for _ in range(n):
        meter.redraw(True, now)
        meter.failed(SurfaceFailure.Occluded, now)


def spin_unpaced(mut meter: SurfaceMeter, n: Int, now: Int):
    for _ in range(n):
        meter.redraw(False, now)
        meter.presented(now)


def test_the_guard_warns_once_after_two_seconds_of_spinning() raises:
    var start = S0
    var meter = SurfaceMeter("main", start)
    meter.set_pacing(Pacing.Failed(-6661))
    spin_failed(meter, 5000, start)
    assert_false(Bool(meter.tick(start + sec(1))))
    spin_failed(meter, 5000, start)
    var w = meter.tick(start + sec(2))
    assert_true(Bool(w))
    var warning = w.value()
    assert_true("main" in warning and "5000 failed acquires/s" in warning and "occluded 5000" in warning)
    assert_true("display link failed (-6661)" in warning)
    spin_failed(meter, 5000, start)
    assert_false(Bool(meter.tick(start + sec(3))))
    var m2 = SurfaceMeter("main", start)
    spin_unpaced(m2, 1000, start)
    assert_false(Bool(m2.tick(start + sec(1))))
    spin_unpaced(m2, 60, start)
    assert_false(Bool(m2.tick(start + sec(2))))
    spin_unpaced(m2, 1000, start)
    assert_false(Bool(m2.tick(start + sec(3))))
    spin_unpaced(m2, 1000, start)
    var w2 = m2.tick(start + sec(4))
    assert_true(Bool(w2) and "1000 redraws/s (1000 unpaced)" in w2.value())
    var m3 = SurfaceMeter("main", start)
    for s in range(1, 6):
        spin_unpaced(m3, 360, start)
        assert_false(Bool(m3.tick(start + sec(s))))


def test_pacing_of() raises:
    assert_true(pacing_of(Optional[LinkState](LinkState.Active()), Optional[Int](), False) == Pacing.DisplayLink())
    assert_true(pacing_of(Optional[LinkState](LinkState.Stopped()), Optional[Int](), True) == Pacing.Unpaced())
    assert_true(pacing_of(Optional[LinkState](), Optional[Int](-5), True) == Pacing.Failed(-5))
    assert_true(pacing_of(Optional[LinkState](), Optional[Int](), False) == Pacing.Idle())


# ---- walk tests: the real meter beside `Old`, a transcription of the code it replaced ----


struct Old(Copyable):
    var totals: SurfaceCounts
    var base: SurfaceCounts
    var started: Int
    var pacing: Pacing
    var waited_: Bool
    var hot: Int
    var warned: Bool
    var s_name: String
    var s_totals: SurfaceCounts
    var s_per_second: SurfaceCounts
    var s_pacing: Pacing
    var s_has_published: Bool
    var s_published: Int

    def __init__(out self, name: String, started: Int):
        self.totals = SurfaceCounts()
        self.base = SurfaceCounts()
        self.started = started
        self.pacing = Pacing.Idle()
        self.waited_ = False
        self.hot = 0
        self.warned = False
        self.s_name = name
        self.s_totals = SurfaceCounts()
        self.s_per_second = SurfaceCounts()
        self.s_pacing = Pacing.Idle()
        self.s_has_published = False
        self.s_published = 0

    def redraw(mut self, paced: Bool, now: Int):
        self.totals.redraws += 1
        if (not paced) and not self.waited_:
            self.totals.unpaced += 1
        self.waited_ = False
        _ = self.tick(now)

    def waited(mut self):
        self.waited_ = True

    def presented(mut self, now: Int):
        self.totals.presents += 1
        _ = self.tick(now)

    def configured(mut self, now: Int):
        self.totals.configures += 1
        _ = self.tick(now)

    def skipped(mut self, now: Int):
        self.totals.skipped += 1
        _ = self.tick(now)

    def failed(mut self, f: SurfaceFailure, now: Int):
        if f == SurfaceFailure.Occluded:
            self.totals.occluded += 1
        elif f == SurfaceFailure.Timeout:
            self.totals.timeouts += 1
        else:
            self.totals.outdated += 1
        _ = self.tick(now)

    def turn(mut self, woke: Bool, waited: Bool, now: Int):
        self.totals.turns += 1
        if woke:
            self.totals.wakes += 1
        self.waited_ = self.waited_ or waited
        _ = self.tick(now)

    def set_pacing(mut self, p: Pacing):
        self.pacing = p.copy()
        self.s_pacing = p.copy()

    def summary(self) -> String:
        var st = SurfaceStats()
        st.name = self.s_name
        st.totals = self.s_totals
        st.per_second = self.s_per_second
        st.pacing = self.s_pacing.copy()
        return st.summary()

    def tick(mut self, now: Int) -> Optional[String]:
        var elapsed = now - self.started if now > self.started else 0
        self.s_totals = self.totals
        if elapsed < WINDOW:
            return Optional[String]()
        self.s_per_second = self.totals.since(self.base).per(Float64(elapsed) / 1_000_000_000.0)
        self.s_has_published = True
        self.s_published = now
        var rates = self.s_per_second
        if rates.failed() > SPIN_RATE or rates.unpaced > SPIN_RATE:
            self.hot += 1
        else:
            self.hot = 0
        var summary = self.summary()
        self.base = self.totals
        self.started = now
        if self.hot < SPIN_SECONDS:
            return Optional[String]()
        var was = self.warned
        self.warned = True
        if was:
            return Optional[String]()
        return Optional[String]("rune: surface has spun for " + String(self.hot) + " s, a bug in Rune: " + summary)


def opt_eq(a: Optional[String], b: Optional[String]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if a:
        return a.value() == b.value()
    return True


def walk(events: List[Int]) raises:
    var start = S0
    var nw = SurfaceMeter("main", start)
    var old = Old("main", start)
    var at = start
    var before = 0  # "now" for events that must not roll
    for k in range(len(events)):
        var ev = events[k]
        var tick_dt = 0
        if ev == 0:
            for _ in range(SPIN_RATE + 1):
                nw.failed(SurfaceFailure.Occluded, before)
                old.failed(SurfaceFailure.Occluded, before)
            nw.failed(SurfaceFailure.Timeout, before)
            old.failed(SurfaceFailure.Timeout, before)
            nw.failed(SurfaceFailure.Outdated, before)
            old.failed(SurfaceFailure.Outdated, before)
            tick_dt = sec(1)
        elif ev == 1:
            for _ in range(SPIN_RATE + 1):
                nw.redraw(False, before)
                old.redraw(False, before)
            tick_dt = sec(1)
        elif ev == 2:
            nw.configured(before)
            old.configured(before)
            for _ in range(60):
                nw.redraw(True, before)
                old.redraw(True, before)
                nw.presented(before)
                old.presented(before)
            nw.skipped(before)
            old.skipped(before)
            nw.turn(True, False, before)
            old.turn(True, False, before)
            tick_dt = sec(1)
        elif ev == 3:
            nw.waited()
            old.waited()
            nw.redraw(False, before)
            old.redraw(False, before)
            nw.turn(True, True, before)
            old.turn(True, True, before)
            nw.redraw(False, before)
            old.redraw(False, before)
            nw.turn(False, False, before)
            old.turn(False, False, before)
            nw.redraw(False, before)
            old.redraw(False, before)
            nw.waited()
            old.waited()
        elif ev == 4:
            var early = at + 500_000_000
            assert_true(opt_eq(nw.tick(early), old.tick(early)))
        elif ev == 5:
            tick_dt = sec(3)
        else:
            nw.set_pacing(Pacing.Failed(-6661))
            old.set_pacing(Pacing.Failed(-6661))
        if tick_dt > 0:
            at += tick_dt
            assert_true(opt_eq(nw.tick(at), old.tick(at)))
        var s = nw.stats.copy()
        assert_equal(s.name, old.s_name)
        assert_true(s.totals == old.s_totals)
        assert_true(s.per_second == old.s_per_second)
        assert_true(s.pacing == old.s_pacing)
        assert_equal(s.has_published, old.s_has_published)
        assert_equal(s.published, old.s_published)
        assert_true(nw.totals() == old.totals)


def test_every_sequence_of_seconds_publishes_and_warns_as_the_old_meter_did() raises:
    var alpha = 7
    for length in range(1, 6):
        var total = 1
        for _ in range(length):
            total *= alpha
        for n0 in range(total):
            var seq = List[Int]()
            var n = n0
            for _ in range(length):
                seq.append(n % alpha)
                n //= alpha
            walk(seq)


def test_spinning_warns_once_on_the_second_hot_second_in_a_row() raises:
    var spin = Spin.Calm()
    assert_true(step(spin, Rolled(True)).is_empty())
    assert_true(spin == Spin.Hot(1))
    assert_true(step(spin, Rolled(False)).is_empty())
    assert_true(spin == Spin.Calm())
    _ = step(spin, Rolled(True))
    var e = step(spin, Rolled(True))
    assert_true(len(e) == 1 and e.items[0] == SpinEffect(2))
    assert_true(spin == Spin.Warned())
    assert_true(step(spin, Rolled(True)).is_empty())
    assert_true(step(spin, Rolled(False)).is_empty())
    assert_true(step(spin, Rolled(True)).is_empty())
    assert_true(spin == Spin.Warned())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
