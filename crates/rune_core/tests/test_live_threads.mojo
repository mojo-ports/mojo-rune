# Deterministic single-threaded equivalents of the three upstream thread-race tests in
# crates/rune-core/src/live/tests.rs and live/wake_tests.rs. Each interleaving the threads could produce is
# replayed in a fixed order, and the same invariant is checked after every step.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_live_threads.mojo
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.live_store import LiveStore, WAKE_PENDING, WAKE_HIDDEN
from rune_core.live import *


# ---------------------------------------------------------------- concurrent_producers_never_tear_color_lanes
# Four writers publish in round-robin (writer w, round i -> n = 4i + w). After every publish the reader
# checks every lane of the latest value, as the threaded reader did.
def test_concurrent_producers_never_tear_color_lanes() raises:
    var s = LiveStore()
    var live = Live.new_lanes(s, SIMD[DType.float32, 4](1.0, 1.0, 1.0, 1.0), 4)
    for i in range(20000):
        for writer in range(4):
            var n = Float32(i * 4 + writer)
            _ = live.set_lanes(s, SIMD[DType.float32, 4](n, n, n, n), 4)
            var c = live.get_lanes(s)
            assert_equal(c[0], c[1])
            assert_equal(c[0], c[2])
            assert_equal(c[0], c[3])


# ---------------------------------------------------------------- concurrent_velocity_and_pulse_updates_remain_coherent
def v4(x: Float32) -> SIMD[DType.float32, 4]:
    return SIMD[DType.float32, 4](x, x, x, x)


def test_concurrent_velocity_and_pulse_updates_remain_coherent() raises:
    var s = LiveStore()
    var live = Live.new_lanes(s, v4(0.0), 4)
    var bound = Bound.new(live.binding(), P_RECT)
    var clock: UInt64 = 1
    var observed = 0
    _ = bound.read(s, clock, 0.0)  # the initial Snap, as the Rust test's first read
    # Alternate the two producers and read after each publish, as the threaded reader did.
    for i in range(1, 20001):
        var base = Float32(i * 2)
        var vel = base + 0.5
        var to = encode_lanes(v4(base), 4).value()
        var velocity = encode_lanes(v4(vel), 4).value()
        live.set_with_velocity_bits(s, to, velocity)
        var op = bound.read(s, clock, 0.0)
        if op[0] and op[0].value().kind == LATCH_MOVING:
            observed += 1
            var o = op[0].value()
            var t = decode_lanes(o.a)
            var vv = decode_lanes(o.b)
            assert_equal(t[0], t[1])
            assert_equal(t[0], t[2])
            assert_equal(t[0], t[3])
            assert_equal(vv[0], vv[1])
            assert_equal(vv[0], vv[2])
            assert_equal(vv[0], vv[3])
            assert_equal(vv[0], t[0] + 0.5)

        var rest = Float32(i * 2 + 1)
        var active = rest + 0.25
        var hold_ms = UInt64(i % 1000 + 1)
        live.pulse_bits(s, encode_lanes(v4(active), 4).value(), encode_lanes(v4(rest), 4).value(), hold_ms * 1000000)
        var pop = bound.read(s, clock, 0.0)
        if pop[0] and pop[0].value().kind == LATCH_PULSE:
            observed += 1
            var o = pop[0].value()
            var a = decode_lanes(o.a)
            var r = decode_lanes(o.b)
            assert_equal(a[0], a[1])
            assert_equal(a[0], a[2])
            assert_equal(a[0], a[3])
            assert_equal(r[0], r[1])
            assert_equal(r[0], r[2])
            assert_equal(r[0], r[3])
            assert_equal(a[0], r[0] + 0.25)
            var idx = (UInt64(r[0]) - 1) // 2
            var expected_hold = Float64((idx % 1000) + 1) * 1e-3
            assert_true(abs(o.hold - expected_hold) < 1e-9)
    assert_true(observed > 0)


# ---------------------------------------------------------------- every_ordering_wakes_at_least_once_and_never_while_hidden
# The wake protocol split into its steps (publisher store/wake, hide store/wake, show store/wake, take).
# Every ordering of each set of programs, with up to two takes anywhere, is replayed and checked against
# the reference model after each step: no wake while hidden, and pending work in a visible window at rest
# has a wake after the last stretch began.
comptime PUB_STORE: Int = 0
comptime PUB_WAKE: Int = 1
comptime HIDE_STORE: Int = 2
comptime HIDE_WAKE: Int = 3
comptime SHOW_STORE: Int = 4
comptime SHOW_WAKE: Int = 5
comptime TAKE: Int = 6


struct Model(Copyable, Movable):
    var visible: Bool
    var pending: Bool
    var fresh: List[Bool]
    var was_visible: List[Bool]
    var armed: Bool
    var fired: Int

    def __init__(out self, visible: Bool, programs: Int):
        self.visible = visible
        self.pending = False
        self.fresh = List[Bool]()
        self.was_visible = List[Bool]()
        for _ in range(programs):
            self.fresh.append(False)
            self.was_visible.append(visible)
        self.armed = False
        self.fired = 0

    def play(mut self, p: Int, step: Int):
        if step == PUB_STORE:
            self.fresh[p] = not self.pending
            self.was_visible[p] = self.visible
            self.pending = True
        elif step == PUB_WAKE:
            # Only a publisher that found an idle, visible window wakes.
            if self.fresh[p] and self.was_visible[p] and self.visible:
                self.fired += 1
        elif step == HIDE_STORE:
            self.visible = False
        elif step == SHOW_STORE:
            self.armed = (not self.visible) and self.pending
            self.visible = True
        elif step == SHOW_WAKE:
            if self.armed:
                self.fired += 1
        elif step == TAKE:
            if self.visible:
                self.pending = False


struct Run(Movable):
    var s: LiveStore
    var w: UInt32
    var model: Model
    var held: List[Int]  # per program: the flags its store returned, -1 when none is held
    var stretch: Int

    def __init__(out self, visible: Bool, programs: Int):
        self.s = LiveStore()
        self.w = self.s.new_wake()
        if not visible:
            self.s.wake_visible(self.w, False)
        self.model = Model(visible, programs)
        self.held = List[Int]()
        for _ in range(programs):
            self.held.append(-1)
        self.stretch = 0

    def play(mut self, p: Int, step: Int) raises:
        var visible_before = (self.s.wake_flags[Int(self.w)] & WAKE_HIDDEN) == 0
        if step == PUB_STORE:
            self.held[p] = Int(self.s.wake_set_pending(self.w))
        elif step == PUB_WAKE:
            self.s.wake_after_publish(self.w, UInt8(self.held[p]))
            self.held[p] = -1
        elif step == HIDE_STORE:
            self.held[p] = Int(self.s.wake_set_visible(self.w, False))
        elif step == HIDE_WAKE:
            self.s.wake_after_visibility(self.w, False, UInt8(self.held[p]))
            self.held[p] = -1
        elif step == SHOW_STORE:
            self.held[p] = Int(self.s.wake_set_visible(self.w, True))
        elif step == SHOW_WAKE:
            self.s.wake_after_visibility(self.w, True, UInt8(self.held[p]))
            self.held[p] = -1
        elif step == TAKE:
            if (self.s.wake_flags[Int(self.w)] & WAKE_HIDDEN) == 0:
                _ = self.s.wake_take_visible(self.w)
        self.model.play(p, step)
        var fired = self.s.wake_fires[Int(self.w)]
        assert_equal(fired, self.model.fired)
        assert_equal(self.s.wake_fires_hidden[Int(self.w)], 0)
        var probe = self.s.wake_probe(self.w)
        assert_equal(probe[0], self.model.visible)
        assert_equal(probe[1], self.model.pending)
        if (step == SHOW_STORE and not visible_before) or step == TAKE or (step == PUB_STORE and self.model.fresh[p]):
            self.stretch = fired
        var all_rest = True
        for k in range(len(self.held)):
            if self.held[k] != -1:
                all_rest = False
        if all_rest and probe[0] and probe[1]:
            assert_true(fired > self.stretch)


def run_paths(visible: Bool, programs: List[List[Int]], paths: List[List[Int]]) raises:
    for path in paths:
        var run = Run(visible, len(programs))
        for e in path:
            run.play(e // 8, e % 8)


def visit(
    programs: List[List[Int]],
    mut at: List[Int],
    takes: Int,
    mut path: List[Int],
    mut out: List[List[Int]],
):
    var done = True
    for p in range(len(programs)):
        if at[p] != len(programs[p]):
            done = False
    if done:
        out.append(path.copy())
        return
    if takes > 0:
        path.append(0 * 8 + TAKE)
        visit(programs, at, takes - 1, path, out)
        _ = path.pop()
    for p in range(len(programs)):
        if at[p] == len(programs[p]):
            continue
        path.append(p * 8 + programs[p][at[p]])
        at[p] += 1
        visit(programs, at, takes, path, out)
        at[p] -= 1
        _ = path.pop()


def interleave(visible: Bool, programs: List[List[Int]], takes: Int) raises:
    var at = List[Int]()
    for _ in range(len(programs)):
        at.append(0)
    var out = List[List[Int]]()
    var path = List[Int]()
    visit(programs, at, takes, path, out)
    run_paths(visible, programs, out)


def programs_of(a: List[Int], b: List[Int]) -> List[List[Int]]:
    var r = List[List[Int]]()
    r.append(a.copy())
    r.append(b.copy())
    return r^


def test_every_ordering_wakes_at_least_once_and_never_while_hidden() raises:
    var publish: List[Int] = [PUB_STORE, PUB_WAKE]
    var hide: List[Int] = [HIDE_STORE, HIDE_WAKE]
    var show: List[Int] = [SHOW_STORE, SHOW_WAKE]
    var host: List[Int] = [HIDE_STORE, HIDE_WAKE, SHOW_STORE, SHOW_WAKE]
    for takes in range(3):
        for visible in [True, False]:
            interleave(visible, programs_of(publish, host), takes)
            interleave(visible, programs_of(publish, show), takes)
            interleave(visible, programs_of(publish, hide), takes)
            var three = List[List[Int]]()
            three.append(publish.copy())
            three.append(publish.copy())
            three.append(host.copy())
            interleave(visible, three, takes)
            var three_show = List[List[Int]]()
            three_show.append(publish.copy())
            three_show.append(publish.copy())
            three_show.append(show.copy())
            interleave(visible, three_show, takes)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
