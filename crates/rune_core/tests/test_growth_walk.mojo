# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth/walk.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: mojo run --Werror --fp-mode contract=off -I core -I motion core/test_growth_walk.mojo
"""A walk over a growth row's events, checked after every one against `origin/dev`'s own fields and
branches (the `Dev` struct below, transcribed literally from upstream; it never calls the code under
test). Every sequence of events up to DEPTH long, from two resting heights."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.growth import *
from rune_core.growth_testutil import fold_kind
from rune_motion.spring import Spring

comptime D_START: Float32 = 1.875 * 60.0
comptime D_RAMP_PER_S: Float32 = 28.2
comptime D_MAX: Float32 = 11.5 * 60.0
comptime D_MAX_LONG: Float32 = 16.0 * 60.0
comptime D_LONG_DISTANCE: Float32 = 240.0
comptime D_CARRYING_TAIL: Float32 = 7.5 * 60.0
comptime D_NEAR: Float32 = 36.0
comptime D_MASK_GROW: Float32 = 5.0 * 60.0
comptime D_MAX_DECEL: Float32 = 1800.0
comptime D_APPROACH: Float32 = 14.0
comptime D_APPROACH_MIN: Float32 = 3.0

comptime P_WINDOW: Float32 = 0.5
comptime P_TRAIL: Float32 = 5.2
comptime P_MIN: Float32 = 10.0
comptime P_STEADY: Float32 = 3.0
comptime P_RESTART_AFTER: Float32 = 0.4
comptime P_RESTART_DECAY: Float32 = 0.25
comptime P_LAND: Float32 = 18.0
comptime P_LAND_RAMP: Float32 = 0.15
comptime P_LAND_MIN: Float32 = 8.0
comptime P_MAX: Float32 = 40.0
comptime P_ACCEL: Float32 = 6000.0

comptime DEV_SUBSTEP: Float32 = 1.0 / 240.0
comptime DEV_FOLD_FEATHER_GROW: Float32 = 600.0
comptime DEV_WHOLE_REACH: Float32 = 300.0
comptime DEV_SETTLE: Float32 = 1.0 / 16.0
comptime DEV_SETTLE_V: Float32 = 1.5


struct Dev(Copyable):
    var h: Float32
    var h_exact: Float64
    var v: Float32
    var target: Float32
    var age: Float32
    var mask: Float32
    var streaming: Bool
    var whole: Bool
    var duration: Float32
    var span: Float32
    var glide: Optional[Spring]
    var feather: Optional[Float32]
    var limit: Float32
    var stage: Optional[Float32]
    var has_slide: Bool
    var slide_a: Float32
    var slide_b: Float32
    var lift_cap: Optional[Float32]
    var riding: Bool
    var restore: Float32
    var give: Optional[Float32]
    var paced: Bool
    var rate: Float32
    var ended: Float32
    var restart: Float32
    var shut: Bool

    def __init__(out self, h: Float32):
        self.h = h
        self.h_exact = Float64(h)
        self.v = 0.0
        self.target = h
        self.age = 0.0
        self.mask = 0.0
        self.streaming = False
        self.whole = False
        self.duration = 0.0
        self.span = 0.0
        self.glide = None
        self.feather = None
        self.limit = infinity32()
        self.stage = None
        self.has_slide = False
        self.slide_a = 0.0
        self.slide_b = 0.0
        self.lift_cap = None
        self.riding = False
        self.restore = 0.0
        self.give = None
        self.paced = False
        self.rate = 0.0
        self.ended = 0.0
        self.restart = 0.0
        self.shut = False

    def exact_h(self) -> Float64:
        if Float32(self.h_exact) == self.h:
            return self.h_exact
        return Float64(self.h)

    def set_exact_h(mut self, h: Float64):
        self.h_exact = h
        self.h = Float32(h)

    def moving(self) -> Bool:
        return not self.at_rest(Float32(Float64(self.target) - self.exact_h())) or self.mask > 0.01

    def at_rest(self, remaining: Float32) -> Bool:
        var distance: Float32
        var speed: Float32
        if self.duration > 0.0 or self.target == 0.0:
            distance = 1.0 / 128.0
            speed = 0.5
        else:
            distance = DEV_SETTLE
            speed = DEV_SETTLE_V
        return fabs(remaining) <= distance and fabs(self.v) <= speed

    def retarget(mut self, target: Float32):
        if fabs(target - self.target) > 1e-4:
            var lift = self.lift()
            var restart = self.streaming and not self.moving() and self.age > P_RESTART_AFTER
            if not self.moving():
                self.age = 0.0
            if self.streaming:
                self.rate += fmax(target - self.target, 0.0) / P_WINDOW
                if restart:
                    self.restart = P_RESTART_DECAY
            self.target = target
            self.span = fabs(target - self.h)
            self.stage = None
            self.give = None
            self.shut = Bool(self.glide) and target < self.h
            if Bool(self.glide):
                if target < self.h and self.h > self.limit:
                    self.set_exact_h(Float64(fmax(self.limit, target)))
                elif target > self.h and target > self.limit:
                    self.stage = Optional[Float32](fmax(self.limit, self.h))
                self.span = fabs(target - self.h)
            var d = target - self.h
            if lift > 1.0 / 64.0 and fabs(d) > 1.0 / 64.0:
                self.has_slide = True
                self.slide_a = lift * target / d
                self.slide_b = -lift / d
            else:
                self.has_slide = False
            self.lift_cap = Optional[Float32](lift) if (self.has_slide and d < 0.0) else None
            self.riding = False

    def lift(self) -> Float32:
        if not self.has_slide:
            return 0.0
        var raw = fmax(self.slide_a + self.slide_b * self.h, 0.0)
        if self.lift_cap:
            return fmin(raw, self.lift_cap.value())
        return raw

    def hide_above(mut self, above: Float32) -> Float32:
        var pinned = self.lift() + self.h
        var cut = fmax(fmin(above, self.h - self.target), 0.0)
        self.set_exact_h(self.exact_h() - Float64(cut))
        self.span = fabs(self.target - self.h)
        self.has_slide = True
        self.slide_a = pinned
        self.slide_b = -1.0
        self.lift_cap = None
        self.riding = True
        return cut

    def ride_up(mut self, rise: Float32):
        var from_ = self.lift()
        var h = self.h
        var stage = fmin(h + fmax(rise, 0.0), self.target)
        var d = stage - h
        var end = self.target - stage
        var b: Float32 = (end - from_) / d if d > 1.0 / 64.0 else Float32(0.0)
        self.has_slide = True
        self.slide_a = from_ - b * h if d > 1.0 / 64.0 else end
        self.slide_b = b
        self.lift_cap = None
        self.riding = False
        self.stage = Optional[Float32](stage)
        self.span = d

    def shutting_fold(self) -> Bool:
        return Bool(self.glide) and self.h > self.target + 0.01

    def set_kind(mut self, streaming: Bool, whole: Bool, glide_in: Optional[GlideLimit]):
        self.streaming = streaming
        self.whole = whole
        if streaming and not self.paced and Bool(self.stage) and Bool(self.glide) and not self.shut:
            return
        if streaming and not self.paced:
            self.restart = 0.0
        self.paced = self.paced or streaming
        var has_glide = Bool(glide_in) and not streaming
        if not has_glide:
            var had_stage = Bool(self.stage)
            self.stage = None
            if had_stage and not self.riding and self.has_slide:
                var a = self.slide_a
                var b = self.slide_b
                var at_target = a + b * self.target
                if not isfinite(at_target) or fabs(at_target) > 1e-4:
                    var lift = self.lift()
                    var d = self.target - self.h
                    var ok = False
                    if lift > 1e-4 and fabs(d) >= 1e-4:
                        var na = lift * self.target / d
                        var nb = -lift / d
                        if isfinite(na) and isfinite(nb):
                            ok = True
                            self.slide_a = na
                            self.slide_b = nb
                    self.has_slide = ok
                    self.lift_cap = Optional[Float32](lift) if (ok and d < 0.0) else None
            self.shut = False
        if has_glide:
            var g = glide_in.value()
            self.glide = Optional[Spring](g.glide.spring)
            self.feather = g.glide.feather
            self.limit = g.limit
        else:
            self.glide = None
            self.feather = None
            self.limit = infinity32()

    def step(mut self, spring_in: Spring, edge: StreamEdge, carrying_tail: Bool):
        var prev_h = self.h
        var dt = DEV_SUBSTEP
        var spring = spring_in.with_duration(fmax(spring_in.duration, self.duration) * fmax(edge.duration, 0.05))
        var aim = self.stage.value() if self.stage else self.target
        var h64 = self.exact_h()
        var aim64 = Float64(aim)
        var target64 = Float64(self.target)
        var rem64 = aim64 - h64
        var rem = Float32(rem64)
        if Bool(self.stage) and fabs(rem) < DEV_SETTLE:
            self.restore += self.lift()
            self.has_slide = False
            self.lift_cap = None
            self.riding = False
            self.set_exact_h(target64)
            self.v = 0.0
            self.stage = None
        elif not self.stage and self.at_rest(rem):
            self.set_exact_h(target64)
            self.v = 0.0
            if self.paced:
                self.age += dt
        elif self.paced and rem > 0.0:
            self.climb(rem, carrying_tail)
        elif Bool(self.glide) and not self.streaming:
            var own = self.glide.value()
            var ov = own.sample(Float32(-rem64), self.v, 0.0, dt)
            var next64 = aim64 + Float64(ov[0])
            var landed = (rem64 >= 0.0 and next64 >= aim64) or (rem64 <= 0.0 and next64 <= aim64)
            self.set_exact_h(aim64 if landed else next64)
            self.v = 0.0 if landed else ov[1]
            self.age += dt
        elif self.whole:
            var sp = spring.with_duration(spring.duration * fmax(sqrt(self.span / DEV_WHOLE_REACH), 1.0))
            var rem_t = target64 - h64
            var ov = sp.sample(Float32(-rem_t), self.v, 0.0, dt)
            var next64 = target64 + Float64(ov[0])
            var landed = (rem_t >= 0.0 and next64 >= target64) or (rem_t <= 0.0 and next64 <= target64)
            self.set_exact_h(target64 if landed else next64)
            self.v = 0.0 if landed else ov[1]
            self.age += dt
        else:
            var rem_t = target64 - h64
            var ov = spring.sample(Float32(-rem_t), self.v, 0.0, dt)
            var cap: Float32 = D_MAX_LONG if fabs(rem) > D_LONG_DISTANCE else D_MAX
            if carrying_tail:
                cap = fmin(cap, D_CARRYING_TAIL)
            cap = fmin(cap, D_START * exp(D_RAMP_PER_S * self.age))
            if self.streaming and rem > 0.0 and rem < D_NEAR:
                cap = fmin(cap, (0.085 * rem + 0.65 * fmin(rem / 4.0, 1.0)) * 60.0 * edge.catch_up)
            var braking = sqrt(2.0 * D_MAX_DECEL * fabs(rem))
            cap = fmax(cap, fmin(fabs(self.v) - D_MAX_DECEL * dt, braking))
            cap = fmin(cap, D_APPROACH * fabs(rem) + D_APPROACH_MIN)
            var d = target64 + Float64(ov[0]) - h64
            var lim = Float64(cap * dt)
            d = dclamp(d, -lim, lim)
            var landed = (rem_t >= 0.0 and d >= rem_t) or (rem_t <= 0.0 and d <= rem_t)
            if landed:
                d = rem_t
            self.set_exact_h(h64 + d)
            self.v = 0.0 if landed else Float32(d / Float64(dt))
            self.age += dt
        var left = fmax(self.target - self.h, 0.0)
        var aim2: Float32
        if left > 0.25:
            if self.streaming or self.paced:
                aim2 = fmin(edge.mask_max, fmax(left * 2.0, fmin(edge.floor, left * 2.5)))
            else:
                aim2 = fmin(edge.mask_max, fmax(edge.floor, 1.5 * left))
        else:
            aim2 = 0.0
        if Bool(self.glide) and not self.streaming:
            var l2 = fabs(self.target - self.h)
            var riding = self.riding
            var faim: Float32 = 0.0
            if l2 > 0.25 and not riding:
                var fe = self.feather.value() if self.feather else edge.mask_max
                faim = fmin(fe, 1.5 * l2)
            if faim > self.mask:
                self.mask = fmin(self.mask + DEV_FOLD_FEATHER_GROW * dt, faim)
            else:
                self.mask = faim
        elif aim2 > self.mask:
            if self.streaming or self.paced:
                var dh = fmax(self.h - prev_h, 0.0)
                self.mask = fmin(self.mask + fmin(dh, D_MASK_GROW * dt), aim2)
            else:
                self.mask = fmin(self.mask + D_MASK_GROW * dt, aim2)
        else:
            self.mask = fmax(self.mask - edge.shrink * dt, aim2)
        self.rate *= exp(-dt / P_WINDOW)
        if not self.moving():
            if Bool(self.stage):
                self.restore += self.lift()
                self.has_slide = False
                self.lift_cap = None
                self.riding = False
                self.stage = None
            self.set_exact_h(target64)
            self.v = 0.0
            if not self.shut:
                self.has_slide = False
                self.lift_cap = None
                self.riding = False
            if not self.streaming:
                self.paced = False
                self.rate = 0.0
                self.ended = 0.0

    def climb(mut self, rem: Float32, carrying_tail: Bool):
        var dt = DEV_SUBSTEP
        self.ended = Float32(0.0) if self.streaming else self.ended + dt
        var landing = fmin(self.ended / P_LAND_RAMP, 1.0)
        var boost = fclamp(self.restart / P_RESTART_DECAY, 0.0, 1.0)
        var floor_ = P_STEADY + (P_MIN - P_STEADY) * boost
        self.restart = fmax(self.restart - dt, 0.0)
        var w = fclamp(self.rate / P_TRAIL, floor_ + (P_LAND - floor_) * landing, P_MAX)
        var a = fclamp(w * w * rem - 2.0 * w * self.v, -P_ACCEL, P_ACCEL)
        var cap: Float32 = D_MAX_LONG if rem > D_LONG_DISTANCE else D_MAX
        if carrying_tail:
            cap = fmin(cap, D_CARRYING_TAIL)
        var v = fmin(fmax(self.v + a * dt, P_LAND_MIN * landing), fmin(cap, sqrt(2.0 * P_ACCEL * rem)))
        if v * dt >= rem:
            self.h = self.target
            self.v = 0.0
        else:
            self.h += v * dt
            self.v = v
        self.age += dt


enum EvKind(Copyable, ImplicitlyCopyable, Equatable):
    case Kind
    case Retarget
    case HideAbove
    case RideUp
    case Step


@fieldwise_init
struct Ev(Copyable, ImplicitlyCopyable):
    var kind: EvKind
    var streaming: Bool
    var whole: Bool
    var fold: Optional[GlideLimit]
    var x: Float32
    var carrying_tail: Bool


def FOLD() -> Spring:
    return Spring(0.18, 0.0)


def alphabet() -> List[Ev]:
    var out = List[Ev]()
    out.append(Ev(EvKind.Kind, False, False, None, 0.0, False))
    out.append(Ev(EvKind.Kind, False, True, None, 0.0, False))
    out.append(Ev(EvKind.Kind, False, False, fold_kind(FOLD(), 900.0), 0.0, False))
    out.append(Ev(EvKind.Kind, False, False, Optional[GlideLimit](GlideLimit(FoldGlide(FOLD(), Optional[Float32](20.0)), 400.0)), 0.0, False))
    out.append(Ev(EvKind.Retarget, False, False, None, 120.0, False))
    out.append(Ev(EvKind.Retarget, False, False, None, 640.0, False))
    out.append(Ev(EvKind.HideAbove, False, False, None, 12.0, False))
    out.append(Ev(EvKind.RideUp, False, False, None, 90.0, False))
    out.append(Ev(EvKind.Step, False, False, None, 0.0, False))
    out.append(Ev(EvKind.Step, False, False, None, 0.0, True))
    return out^


def compare(t: GrowTrack, d: Dev, path: List[Int], e: Int) raises:
    var what = String(" after event path ") + String(e)
    for i in range(len(path)):
        what += "," + String(path[i])
    assert_true(bits(t.h) == bits(d.h), "h" + what)
    assert_true(bits(t.v) == bits(d.v), "v" + what)
    assert_true(bits(t.target) == bits(d.target), "target" + what)
    assert_true(bits(t.age) == bits(d.age), "age" + what)
    assert_true(bits(t.mask) == bits(d.mask), "mask" + what)
    assert_true(bits(t.span) == bits(d.span), "span" + what)
    assert_true(bits(t.restore) == bits(d.restore), "restore" + what)
    assert_true(bits(t.rate) == bits(d.rate), "rate" + what)
    assert_true(bits(t.lift_amount()) == bits(d.lift()), "lift" + what)
    assert_true(t.streaming == d.streaming, "streaming" + what)
    assert_true(Bool(t.give) == Bool(d.give), "give" + what)
    assert_true(t.shut() == d.shut, "shut" + what)
    assert_true(t.shutting_fold() == d.shutting_fold(), "shutting_fold" + what)
    assert_true(Bool(t.glide()) == Bool(d.glide), "fold spring" + what)
    if t.glide():
        assert_true(t.glide().value() == d.glide.value(), "fold spring value" + what)
    assert_true(Bool(t.feather()) == Bool(d.feather), "fold feather" + what)
    if t.feather():
        assert_true(t.feather().value() == d.feather.value(), "fold feather value" + what)
    if t.motion.fold:
        assert_true(bits(t.motion.limit) == bits(d.limit), "fold limit" + what)
    assert_true(t.whole == d.whole, "whole" + what)
    assert_true(t.staged() == Bool(d.stage), "staged" + what)
    assert_true(Bool(t.stop_at()) == Bool(d.stage), "stop_at" + what)
    if t.stop_at():
        assert_true(bits(t.stop_at().value()) == bits(d.stage.value()), "stage" + what)
    assert_true((t.lift.kind == LiftKind.Riding) == d.riding, "riding" + what)
    assert_true((t.lift.kind != LiftKind.Plain) == d.has_slide, "lifted at all" + what)
    assert_true(t.pace.climbing == d.paced, "paced" + what)
    if t.pace.climbing:
        assert_true(bits(t.pace.ended) == bits(d.ended), "ended" + what)


def drive(mut t: GrowTrack, mut d: Dev, ev: Ev, idx: Int, path: List[Int]) raises:
    if ev.kind == EvKind.Kind:
        t.set_kind(ev.streaming, ev.whole, ev.fold)
        d.set_kind(ev.streaming, ev.whole, ev.fold)
    elif ev.kind == EvKind.Retarget:
        t.retarget(ev.x)
        d.retarget(ev.x)
    elif ev.kind == EvKind.HideAbove:
        assert_true(bits(t.hide_above(ev.x)) == bits(d.hide_above(ev.x)), "points cut")
    elif ev.kind == EvKind.RideUp:
        t.ride_up(ev.x)
        d.ride_up(ev.x)
    else:
        t.step(GROWTH(), edge_FEATHER(), ev.carrying_tail)
        d.step(GROWTH(), edge_FEATHER(), ev.carrying_tail)
    compare(t, d, path, idx)


comptime DEPTH = 6


def explore(t: GrowTrack, d: Dev, events: List[Ev], left: Int, mut path: List[Int]) raises:
    if left == 0:
        return
    for i in range(len(events)):
        var t2 = t.copy()
        var d2 = d.copy()
        drive(t2, d2, events[i], i, path)
        path.append(i)
        explore(t2, d2, events, left - 1, path)
        _ = path.pop()


def test_every_sequence_of_events_matches_dev() raises:
    var events = alphabet()
    var froms: List[Float32] = [0.0, 640.0]
    for c in range(2):
        var path = List[Int]()
        explore(GrowTrack.settled(froms[c]), Dev(froms[c]), events, DEPTH, path)


def test_deferred_stage_set_kind_matches_dev() raises:
    var fold = fold_kind(FOLD(), 900.0)
    var t = GrowTrack.settled(28.0)
    var d = Dev(28.0)
    var path = List[Int]()
    var evs = List[Ev]()
    evs.append(Ev(EvKind.Kind, False, False, fold, 0.0, False))
    evs.append(Ev(EvKind.Retarget, False, False, None, 640.0, False))
    evs.append(Ev(EvKind.RideUp, False, False, None, 90.0, False))
    evs.append(Ev(EvKind.Kind, True, False, None, 0.0, False))
    evs.append(Ev(EvKind.Kind, True, True, fold, 0.0, False))
    evs.append(Ev(EvKind.Kind, False, False, None, 0.0, False))
    for i in range(len(evs)):
        drive(t, d, evs[i], i, path)
        path.append(i)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
