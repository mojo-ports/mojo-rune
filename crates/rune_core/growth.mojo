# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/growth.rs (+ growth/{edge,cadence,pace}.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Timeline growth: rows of a growth stack ease their heights on one spring with speed limits per
second; positions derive from the presented heights above. Streaming rows reveal through a feathered
bottom edge. Every cap is per second and the integrator runs fixed 1/240 s substeps.

Deviations: Rust payload enums (Motion, Stage, Lift, Pace, Cadence) are flat structs with a kind enum
(or a bool) plus their payload fields, so state mutates in place; `Option<f32>` fields are
`Optional[Float32]`; the `Substeps` iterator is a struct with `next()`; `pace::*` and `caps::*`
constants are prefixed `PACE_` / `CAP_`. Needs `-I motion` for `Spring` (motion/spring.mojo).
Build floats with `--fp-mode contract=off` for bit-exact comparison with Rust.
"""
from std.math import exp as _exp, sqrt, floor, isfinite, isnan, inf
from std.memory import bitcast
from rune_motion.spring import Spring


# ---------------------------------------------------------------- float helpers (Rust f32 semantics)

def exp(x: Float32) -> Float32:
    """f32 exp evaluated in f64 and rounded once (tracks the host libm `expf`, near correctly rounded)."""
    return Float32(_exp(Float64(x)))


def fmax(a: Float32, b: Float32) -> Float32:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a > b else b


def fmin(a: Float32, b: Float32) -> Float32:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a < b else b


def fclamp(x: Float32, lo: Float32, hi: Float32) -> Float32:
    var r = x
    if r < lo:
        r = lo
    if r > hi:
        r = hi
    return r


def dclamp(x: Float64, lo: Float64, hi: Float64) -> Float64:
    var r = x
    if r < lo:
        r = lo
    if r > hi:
        r = hi
    return r


def fabs(x: Float32) -> Float32:
    return -x if x < 0.0 else (x if x > 0.0 else 0.0)


def bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def bits64(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


def infinity32() -> Float32:
    return inf[DType.float32]()


# ---------------------------------------------------------------- StreamEdge + presets

@fieldwise_init
struct StreamEdge(Copyable):
    """One streaming-edge variant (research/18 §1). Desktop's per-frame values x 60."""
    var name: String
    var mask_max: Float32
    var floor: Float32
    var shrink: Float32
    var catch_up: Float32
    var duration: Float32
    var clip: Bool
    var overflow: Bool
    var word_fade: Float32
    var line_lag: Bool
    var trail: Float32
    var accel: Float32


def edge_FEATHER() -> StreamEdge:
    return StreamEdge("feather", 24.0, 0.0, 300.0, 1.0, 1.0, True, False, 0.10, True, 0.0, 0.0)


def edge_FAST_FEATHER() -> StreamEdge:
    return StreamEdge("fast-feather", 12.0, 6.0, 4.0 * 60.0, 2.4, 0.55, True, False, 0.18, True, 0.0, 0.0)


def edge_NO_MASK() -> StreamEdge:
    return StreamEdge("no-mask", 0.0, 0.0, 28.0 * 60.0, 1.0, 1.0, False, False, 0.0, True, 0.0, 0.0)


def edge_WORD_FADE() -> StreamEdge:
    return StreamEdge("word-fade", 0.0, 0.0, 28.0 * 60.0, 1.0, 1.0, False, False, 0.36, True, 0.0, 0.0)


def edge_ALL() -> List[StreamEdge]:
    return [edge_FEATHER(), edge_FAST_FEATHER(), edge_NO_MASK(), edge_WORD_FADE()]


# ---------------------------------------------------------------- constants

def GROWTH() -> Spring:
    """`timeline.growth`: 0.32 s, bounce 0."""
    return Spring(0.32, 0.0)


comptime WHOLE_REACH: Float32 = 300.0

comptime CAP_START: Float32 = 1.875 * 60.0
comptime CAP_RAMP_PER_S: Float32 = 28.2
comptime CAP_MAX: Float32 = 11.5 * 60.0
comptime CAP_MAX_LONG: Float32 = 16.0 * 60.0
comptime CAP_LONG_DISTANCE: Float32 = 240.0
comptime CAP_CARRYING_TAIL: Float32 = 7.5 * 60.0
comptime CAP_NEAR: Float32 = 36.0
comptime CAP_MASK_GROW: Float32 = 5.0 * 60.0
comptime CAP_MAX_DECEL: Float32 = 1800.0
comptime CAP_APPROACH: Float32 = 14.0
comptime CAP_APPROACH_MIN: Float32 = 3.0

comptime PACE_TAU_RATE: Float32 = 0.50
comptime PACE_TAU_SMOOTH: Float32 = 0.14
comptime PACE_WINDOW: Float32 = 0.50
comptime PACE_C_BASE: Float32 = 7.5
comptime PACE_K_ENV: Float32 = 0.48
comptime PACE_R_0: Float32 = 6.0
comptime PACE_C_CAP: Float32 = 28.8
comptime PACE_K_P_STREAM: Float32 = 4.8
comptime PACE_K_P_TRAIL: Float32 = 3.2
comptime PACE_K_P_LAND: Float32 = 60.0
comptime PACE_LAND_RAMP: Float32 = 0.03
comptime PACE_K_V: Float32 = 40.0
comptime PACE_A_UP: Float32 = 5200.0
comptime PACE_A_BRAKE: Float32 = 7200.0
comptime PACE_J_UP: Float32 = 180000.0
comptime PACE_J_BRAKE: Float32 = 320000.0
comptime PACE_V_MAX: Float32 = 960.0
comptime PACE_RESTART_AFTER: Float32 = 0.4
comptime PACE_RESTART_DECAY: Float32 = 0.25

comptime SUBSTEP: Float32 = 1.0 / 240.0
comptime FOLD_FEATHER_GROW: Float32 = 600.0
comptime SETTLE: Float32 = 1.0 / 16.0
comptime SETTLE_V: Float32 = 1.5


def mount_boost(h: Float32, boost: Float32) -> Float32:
    """Smoothly tapers fresh-mount pickup boost across `h` in [24, 48] pt."""
    var u = fclamp((h - 24.0) / (48.0 - 24.0), 0.0, 1.0)
    return boost * (1.0 - u * u * (3.0 - 2.0 * u))


# ---------------------------------------------------------------- Substeps

@fieldwise_init
struct Substeps(Copyable):
    """A frame's growth steps: whole `SUBSTEP`s, then what is left."""
    var whole: UInt32
    var left: Float32

    @staticmethod
    def from_count(n: Int) -> Substeps:
        return Substeps(UInt32(n), 0.0)

    def next(mut self) -> Optional[Float32]:
        if self.whole > 0:
            self.whole -= 1
            return Optional[Float32](SUBSTEP)
        elif self.left > 0.0:
            var l = self.left
            self.left = 0.0
            return Optional[Float32](l)
        return None


def substeps(dt: Float32) -> Substeps:
    var d = fclamp(dt, 0.0, 1.0) if isfinite(dt) else Float32(0.0)
    var whole = floor(d / SUBSTEP + 1e-4)
    var left = d - whole * SUBSTEP
    return Substeps(UInt32(whole), left if left > 1e-6 else Float32(0.0))


# ---------------------------------------------------------------- state types

@fieldwise_init
struct FoldGlide(Copyable, ImplicitlyCopyable):
    """A fold's own spring and its feather depth (`None`: the stack edge's `mask_max`)."""
    var spring: Spring
    var feather: Optional[Float32]


@fieldwise_init
struct GlideLimit(Copyable, ImplicitlyCopyable):
    """`(FoldGlide, f32)`: a glide with the height at which its bottom leaves the window."""
    var glide: FoldGlide
    var limit: Float32


struct Motion(Copyable, ImplicitlyCopyable):
    """`fold == False`: the stack's spring. Else a fold with its own spring."""
    var fold: Bool
    var spring: Spring
    var feather: Optional[Float32]
    var limit: Float32
    var shut: Bool

    def __init__(out self):
        self.fold = False
        self.spring = Spring(1.0, 0.0)
        self.feather = None
        self.limit = 0.0
        self.shut = False

    @staticmethod
    def Fold(spring: Spring, feather: Optional[Float32], limit: Float32, shut: Bool) -> Motion:
        var m = Motion()
        m.fold = True
        m.spring = spring
        m.feather = feather
        m.limit = limit
        m.shut = shut
        return m


enum StageKind(Copyable, ImplicitlyCopyable, Equatable):
    case Free
    case StopAt
    case RideTo


@fieldwise_init
struct Stage(Copyable, ImplicitlyCopyable):
    """Where a glide's spring stops: Free (the target), StopAt(at), or RideTo(at)."""
    var kind: StageKind
    var at: Float32

    @staticmethod
    def Free() -> Stage:
        return Stage(StageKind.Free, 0.0)

    @staticmethod
    def StopAt(at: Float32) -> Stage:
        return Stage(StageKind.StopAt, at)

    @staticmethod
    def RideTo(at: Float32) -> Stage:
        return Stage(StageKind.RideTo, at)

    def aim(self, target: Float32) -> Float32:
        if self.kind == StageKind.Free:
            return target
        return self.at

    def is_set(self) -> Bool:
        return self.kind != StageKind.Free


enum LiftKind(Copyable, ImplicitlyCopyable, Equatable):
    case Plain
    case Riding
    case Easing


@fieldwise_init
struct Lift(Copyable, ImplicitlyCopyable):
    """How contents draw against the height: None, Riding{pinned}, or Easing{a, b} (`a + b*h` up)."""
    var kind: LiftKind
    var pinned: Float32
    var a: Float32
    var b: Float32

    @staticmethod
    def NoLift() -> Lift:
        return Lift(LiftKind.Plain, 0.0, 0.0, 0.0)

    @staticmethod
    def Riding(pinned: Float32) -> Lift:
        return Lift(LiftKind.Riding, pinned, 0.0, 0.0)

    @staticmethod
    def Easing(a: Float32, b: Float32) -> Lift:
        return Lift(LiftKind.Easing, 0.0, a, b)


enum CadenceKind(Copyable, ImplicitlyCopyable, Equatable):
    case Off
    case Sampling
    case Following
    case Draining


struct Cadence(Copyable, ImplicitlyCopyable):
    """Off / Sampling{previous,last,base} / Following{previous,last,distance,elapsed,braking,lead,space} /
    Draining{bottom}, flat."""
    var kind: CadenceKind
    var previous: Float64
    var last: Float64
    var base: Float32
    var distance: Float32
    var elapsed: Float32
    var braking: Float32
    var lead: Float32
    var space: Float32
    var bottom: Float32

    def __init__(out self):
        self.kind = CadenceKind.Off
        self.previous = 0.0
        self.last = 0.0
        self.base = 0.0
        self.distance = 0.0
        self.elapsed = 0.0
        self.braking = 0.0
        self.lead = 0.0
        self.space = 0.0
        self.bottom = 0.0

    @staticmethod
    def Sampling(previous: Float64, last: Float64, base: Float32) -> Cadence:
        var c = Cadence()
        c.kind = CadenceKind.Sampling
        c.previous = previous
        c.last = last
        c.base = base
        return c

    @staticmethod
    def Following(previous: Float64, last: Float64, distance: Float32, elapsed: Float32, braking: Float32, lead: Float32, space: Float32) -> Cadence:
        var c = Cadence()
        c.kind = CadenceKind.Following
        c.previous = previous
        c.last = last
        c.distance = distance
        c.elapsed = elapsed
        c.braking = braking
        c.lead = lead
        c.space = space
        return c

    @staticmethod
    def Draining(bottom: Float32) -> Cadence:
        var c = Cadence()
        c.kind = CadenceKind.Draining
        c.bottom = bottom
        return c


struct Pace(Copyable, ImplicitlyCopyable):
    """`climbing == False`: Rest. Else Climbing{ended, restart, active, quiet, superseded, cadence}."""
    var climbing: Bool
    var ended: Float32
    var restart: Float32
    var active: Float32
    var quiet: Float32
    var superseded: Bool
    var cadence: Cadence

    def __init__(out self):
        self.climbing = False
        self.ended = 0.0
        self.restart = 0.0
        self.active = 0.0
        self.quiet = 0.0
        self.superseded = False
        self.cadence = Cadence()


def rate_bias(active: Float32) -> Float32:
    return fmax(1.0 - exp(-(active + 0.14) / PACE_TAU_RATE), 0.24)


def with_safe_duration(spring: Spring, dur: Float32) -> Spring:
    if Spring.valid(dur, spring.bounce):
        return Spring(dur, spring.bounce)
    return spring


def _opt_bits(v: Optional[Float32]) -> Optional[UInt32]:
    if v:
        return Optional[UInt32](bits(v.value()))
    return None


# ---------------------------------------------------------------- GrowTrack

struct GrowTrack(Copyable):
    var h: Float32
    var v: Float32
    var target: Float32
    var age: Float32
    var mask: Float32
    var linear_edge: Bool
    var streaming: Bool
    var whole: Bool
    var duration: Float32
    var span: Float32
    var motion: Motion
    var stage: Stage
    var stage_lift_start: Optional[Float32]
    var lift: Lift
    var lift_cap: Optional[Float32]
    var restore: Float32
    var give: Optional[Float32]
    var pace: Pace
    var rate: Float32
    var raw_rate: Float32
    var a: Float32
    var rest_age: Float32
    var rested_at: Optional[Float64]
    var was_moving: Bool
    var h_exact: Float64

    def __init__(out self, h_in: Float32):
        var h = h_in if isfinite(h_in) else Float32(0.0)
        self.h = h
        self.v = 0.0
        self.target = h
        self.age = 0.0
        self.mask = 0.0
        self.linear_edge = False
        self.streaming = False
        self.whole = False
        self.duration = 0.0
        self.span = 0.0
        self.motion = Motion()
        self.stage = Stage.Free()
        self.stage_lift_start = None
        self.lift = Lift.NoLift()
        self.lift_cap = None
        self.restore = 0.0
        self.give = None
        self.pace = Pace()
        self.rate = 0.0
        self.raw_rate = 0.0
        self.a = 0.0
        self.rest_age = 0.0
        self.rested_at = None
        self.was_moving = False
        self.h_exact = Float64(h)

    @staticmethod
    def settled(h: Float32) -> GrowTrack:
        return GrowTrack(h)

    def exact_h(self) -> Float64:
        if Float32(self.h_exact) == self.h:
            return self.h_exact
        return Float64(self.h)

    def set_exact_h(mut self, h: Float64):
        self.h_exact = h
        self.h = Float32(h)

    def with_duration(var self, duration: Float32) -> GrowTrack:
        self.duration = duration
        return self^

    def moving(self) -> Bool:
        return not self.at_rest(Float32(Float64(self.target) - self.exact_h())) or self.mask > 0.01

    def is_fully_idle(self) -> Bool:
        var zero_bits = bits(self.v) | bits(self.a) | bits(self.mask) | bits(self.raw_rate) | bits(self.rate) | bits(self.rest_age)
        return (isfinite(self.target) and bits(self.h) == bits(self.target)
            and bits64(self.h_exact) == bits64(Float64(self.target))
            and isfinite(self.age) and self.age >= 0.0 and zero_bits == 0
            and not self.rested_at and not self.paced() and not self.stage.is_set()
            and (self.shut() or (self.lift.kind == LiftKind.Plain and not self.lift_cap)))

    def at_rest(self, remaining: Float32) -> Bool:
        if self.paced():
            if self.streaming:
                return fabs(remaining) <= SETTLE and fabs(self.v) <= SETTLE_V and fabs(self.a) <= 10.0
            return fabs(remaining) <= 1.0 / 32.0 and fabs(self.v) <= 0.75 and fabs(self.a) <= 25.0
        var distance: Float32
        var speed: Float32
        if self.duration > 0.0 or self.target == 0.0:
            distance = 1.0 / 128.0
            speed = 0.5
        else:
            distance = SETTLE
            speed = SETTLE_V
        return fabs(remaining) <= distance and fabs(self.v) <= speed

    def shift_nested_height(mut self, delta: Float64):
        if not isfinite(delta):
            return
        var old_h = self.h
        self.set_exact_h(self.exact_h() + delta)
        if self.motion.fold:
            self.motion.limit = Float32(Float64(self.motion.limit) + delta)
        self.target = Float32(Float64(self.target) + delta)
        if self.stage.is_set():
            self.stage.at = Float32(Float64(self.stage.at) + delta)
        if self.stage_lift_start:
            self.stage_lift_start = Optional[Float32](Float32(Float64(self.stage_lift_start.value()) + delta))
        var dy = self.h - old_h
        if self.lift.kind == LiftKind.Riding:
            self.lift.pinned += dy
        elif self.lift.kind == LiftKind.Easing:
            self.lift.a -= self.lift.b * dy

    def retarget(mut self, target: Float32):
        if not isfinite(target):
            return
        if fabs(target - self.target) > 1e-4:
            var lift = self.lift_amount()
            var moving = self.moving()
            var restart = self.streaming and not moving and self.rest_age > PACE_RESTART_AFTER
            self.rest_age = 0.0
            self.rested_at = None
            if not moving:
                self.age = 0.0
            if self.streaming:
                var dt_h = fmax(target - self.target, 0.0)
                if dt_h > 1e-4:
                    var fresh_mount = self.h <= 1e-4 and self.rate <= 1e-4
                    self.raw_rate += dt_h / PACE_TAU_RATE
                    if fresh_mount:
                        self.rate = fmin(self.raw_rate, 220.0)
                    if self.pace.climbing:
                        self.pace.quiet = 0.0
                if restart and self.pace.climbing:
                    self.pace.restart = PACE_RESTART_DECAY
                    self.pace.active = 0.0
            var was_deferred = self.is_deferred_stage()
            if was_deferred and self.retarget_deferred_stage(target, lift):
                return
            if was_deferred:
                self.activate_deferred_stream()
            self.target = target
            self.span = fabs(target - self.h)
            self.stage = Stage.Free()
            self.stage_lift_start = None
            self.give = None
            var has_limit = False
            var limit: Float32 = 0.0
            if self.motion.fold:
                self.motion.shut = target < self.h
                has_limit = True
                limit = self.motion.limit
            if has_limit:
                if target < self.h:
                    if not self.streaming and self.paced():
                        self.reset_pace()
                    if self.h > limit:
                        self.set_exact_h(Float64(fmax(limit, target)))
                elif target > self.h and target > limit:
                    self.stage = Stage.StopAt(fmax(limit, self.h))
                self.span = fabs(target - self.h)
            var d = target - self.h
            if lift > 1.0 / 64.0 and fabs(d) > 1.0 / 64.0:
                self.lift = Lift.Easing(lift * target / d, -lift / d)
                self.lift_cap = Optional[Float32](lift) if d < 0.0 else None
            else:
                self.lift = Lift.NoLift()
                self.lift_cap = None

    def lift_amount(self) -> Float32:
        """`GrowTrack::lift()`: how far up from their layout the row's contents draw."""
        if self.lift.kind == LiftKind.Plain:
            return 0.0
        if self.lift.kind == LiftKind.Riding:
            return fmax(self.lift.pinned - self.h, 0.0)
        var raw = fmax(self.lift.a + self.lift.b * self.h, 0.0)
        if self.lift_cap:
            return fmin(raw, self.lift_cap.value())
        return raw

    def has_lift(self) -> Bool:
        if self.lift.kind == LiftKind.Plain:
            return False
        if self.lift.kind == LiftKind.Riding:
            return self.lift.pinned > fmin(self.h, self.target) + 1e-4
        var aim = self.stage.aim(self.target)
        return fmax(self.lift.a + self.lift.b * self.h, self.lift.a + self.lift.b * aim) > 1e-4

    def hide_above(mut self, above: Float32) -> Float32:
        var pinned = self.lift_amount() + self.h
        var cut = fmax(fmin(above, self.h - self.target), 0.0)
        self.set_exact_h(self.exact_h() - Float64(cut))
        self.span = fabs(self.target - self.h)
        self.lift = Lift.Riding(pinned)
        self.lift_cap = None
        return cut

    def cut_nested_above(mut self, cut_in: Float32) -> Float32:
        var cut = fmax(fmin(cut_in, self.h - self.target), 0.0)
        var nh = self.exact_h() - Float64(cut)
        var tg = Float64(self.target)
        self.set_exact_h(tg if (isnan(nh) or nh < tg) else nh)
        self.span = fabs(self.target - self.h)
        self.lift = Lift.NoLift()
        self.lift_cap = None
        return cut

    def ride_up(mut self, rise: Float32):
        self.ride_up_within(rise, infinity32(), 0.0)

    def ride_up_within(mut self, rise: Float32, sweep_in: Float32, spare_in: Float32):
        var from_ = self.lift_amount()
        var h = self.h
        var sweep = fmax(sweep_in, 0.0)
        var spare: Float32 = 0.0 if (from_ > 1.0 / 64.0 or sweep <= 1.0 / 64.0) else fmax(spare_in, 0.0)
        var full = fmax(rise, 0.0)
        var cap = spare + sweep
        var travel = cap if full > cap else full
        var stage = fmin(h + travel, self.target)
        var d = stage - h
        var end = self.target - stage
        var lift_start = h + fmin(spare, fmax(d, 0.0))
        var lift_d = stage - lift_start
        var b: Float32 = (end - from_) / lift_d if lift_d > 1.0 / 64.0 else Float32(0.0)
        self.lift = Lift.Easing(from_ - b * lift_start if lift_d > 1.0 / 64.0 else end, b)
        self.lift_cap = None
        self.stage_lift_start = Optional[Float32](lift_start)
        if from_ <= 1.0 / 64.0 and isfinite(sweep):
            self.stage = Stage.RideTo(stage)
        else:
            self.stage = Stage.StopAt(stage)
        self.span = d

    def shutting_fold(self) -> Bool:
        return self.motion.fold and self.h > self.target + 0.01

    def shut(self) -> Bool:
        return self.motion.fold and self.motion.shut

    def forget_folded(mut self):
        self.lift = Lift.NoLift()
        self.lift_cap = None
        if self.motion.fold:
            self.motion.shut = False

    def glide(self) -> Optional[Spring]:
        if self.motion.fold:
            return Optional[Spring](self.motion.spring)
        return None

    def feather(self) -> Optional[Float32]:
        if self.motion.fold:
            return self.motion.feather
        return None

    def staged(self) -> Bool:
        return self.stage.is_set()

    def stop_at(self) -> Optional[Float32]:
        if self.stage.is_set():
            return Optional[Float32](self.stage.at)
        return None

    def step(mut self, spring: Spring, edge: StreamEdge, carrying_tail: Bool):
        self.step_by(SUBSTEP, spring, edge, carrying_tail, False)

    def step_by(mut self, dt: Float32, spring_in: Spring, edge: StreamEdge, carrying_tail: Bool, superseded: Bool):
        if (not isfinite(dt) or dt <= 0.0 or (self.is_fully_idle() and (edge.shrink >= 0.0 or isnan(edge.shrink)))):
            return
        if not isfinite(self.target):
            self.target = self.h if isfinite(self.h) else Float32(0.0)
        if not isfinite(self.h) or not isfinite(self.h_exact):
            self.set_exact_h(Float64(self.target))
        if not isfinite(self.v):
            self.v = 0.0
        if not isfinite(self.age) or self.age < 0.0:
            self.age = 0.0
        var prev_h = self.h
        self.set_superseded(superseded)
        var snap = spring_in == Spring.NONE() and edge.mask_max == 0.0 and not self.streaming
        var base_dur = fmax(spring_in.duration, self.duration) if isfinite(self.duration) else spring_in.duration
        var dur_mul = fmax(edge.duration, 0.05) if isfinite(edge.duration) else Float32(1.0)
        var spring = with_safe_duration(spring_in, base_dur * dur_mul)
        var aim = self.stage.aim(self.target)
        var h64 = self.exact_h()
        var aim64 = Float64(aim)
        var target64 = Float64(self.target)
        var rem64 = aim64 - h64
        var rem = Float32(rem64)
        var stage_eps: Float32
        if self.stage.kind == StageKind.RideTo and self.lift.kind == LiftKind.Easing:
            var base: Float32 = SETTLE if fabs(self.target - aim) <= 1e-4 else Float32(0.5)
            stage_eps = fmax(base / (1.0 + fabs(self.lift.b)), 1.0 / 128.0)
        elif self.stage.kind == StageKind.StopAt:
            stage_eps = SETTLE
        else:
            stage_eps = SETTLE if fabs(self.target - aim) <= 1e-4 else Float32(1.0)
        if self.stage.is_set() and fabs(rem) < stage_eps:
            self.land_stage(target64)
        elif not self.stage.is_set() and self.at_rest(rem):
            self.set_exact_h(target64)
            self.v = 0.0
            self.a = 0.0
            if snap:
                self.mask = 0.0
            self.decay_rest_step(dt)
        elif self.pace.climbing and rem > 0.0:
            self.rest_age = 0.0
            self.climb(dt, edge, superseded)
        elif self.pace.climbing and rem <= 0.0 and not (not self.streaming and self.motion.fold):
            self.brake_rewrap(dt, spring, h64, target64)
        else:
            self.step_tail(dt, spring, edge, carrying_tail, snap, aim64, rem64, rem, h64, target64)
        self.finish_step(dt, prev_h, edge, target64)

    def step_tail(mut self, dt: Float32, spring_in: Spring, edge: StreamEdge, carrying_tail: Bool, snap: Bool, aim64: Float64, rem64: Float64, rem: Float32, h64: Float64, target64: Float64):
        """The fold / snap / whole / capped-spring branches of `step_by`."""
        var spring = spring_in
        if (not self.streaming or self.stage.is_set()) and self.motion.fold:
            var own = self.motion.spring
            if not self.streaming and self.paced() and rem <= 0.0:
                self.reset_pace()
            if self.stage.kind == StageKind.RideTo:
                own = with_safe_duration(own, fmax(own.duration, GROWTH().duration * sqrt(self.span / WHOLE_REACH)))
            var ov = own.sample(Float32(-rem64), self.v, 0.0, dt)
            var next64 = aim64 + Float64(ov[0])
            var landed = (rem64 >= 0.0 and next64 >= aim64) or (rem64 <= 0.0 and next64 <= aim64)
            self.rest_age = 0.0
            self.set_exact_h(aim64 if landed else next64)
            self.v = 0.0 if landed else ov[1]
            self.age += dt
        elif snap:
            self.set_exact_h(target64)
            self.v = 0.0
            self.mask = 0.0
            self.rest_age = 0.0
            self.age += dt
        elif self.whole:
            self.rest_age = 0.0
            spring = with_safe_duration(spring, spring.duration * fmax(sqrt(self.span / WHOLE_REACH), 1.0))
            var rem_t = target64 - h64
            var ov = spring.sample(Float32(-rem_t), self.v, 0.0, dt)
            var next64 = target64 + Float64(ov[0])
            var landed = (rem_t >= 0.0 and next64 >= target64) or (rem_t <= 0.0 and next64 <= target64)
            self.set_exact_h(target64 if landed else next64)
            self.v = 0.0 if landed else ov[1]
            self.age += dt
        else:
            var rem_t = target64 - h64
            var ov = spring.sample(Float32(-rem_t), self.v, 0.0, dt)
            var o = ov[0]
            var cap: Float32 = CAP_MAX_LONG if fabs(rem) > CAP_LONG_DISTANCE else CAP_MAX
            if carrying_tail:
                cap = fmin(cap, CAP_CARRYING_TAIL)
            cap = fmin(cap, CAP_START * exp(CAP_RAMP_PER_S * self.age))
            if self.streaming and rem > 0.0 and rem < CAP_NEAR:
                var catch_up = fmax(edge.catch_up, 0.0) if isfinite(edge.catch_up) else Float32(1.0)
                cap = fmin(cap, (0.085 * rem + 0.65 * fmin(rem / 4.0, 1.0)) * 60.0 * catch_up)
            var braking = sqrt(2.0 * CAP_MAX_DECEL * fabs(rem))
            cap = fmax(cap, fmin(fabs(self.v) - CAP_MAX_DECEL * dt, braking))
            cap = fmin(cap, CAP_APPROACH * fabs(rem) + CAP_APPROACH_MIN)
            var d = target64 + Float64(o) - h64
            var lim = Float64(fmax(cap, 0.0) * dt)
            lim = lim if (isfinite(lim) and lim >= 0.0) else Float64(0.0)
            d = dclamp(d, -lim, lim)
            var landed = (rem_t >= 0.0 and d >= rem_t) or (rem_t <= 0.0 and d <= rem_t)
            if landed:
                d = rem_t
            self.rest_age = 0.0
            self.set_exact_h(h64 + d)
            self.v = 0.0 if landed else Float32(d / Float64(dt))
            self.age += dt

    def finish_step(mut self, dt: Float32, prev_h: Float32, edge: StreamEdge, target64: Float64):
        """Feather, rate decay and rest handling at the end of `step_by`."""
        var left = fmax(self.target - self.h, 0.0)
        var aim: Float32
        if self.streaming or self.paced():
            aim = fmin(edge.mask_max, 2.0 * left) if left > 1.0 / 32.0 else Float32(0.0)
        elif left > 0.25:
            aim = fmin(edge.mask_max, fmax(edge.floor, 1.5 * left))
        else:
            aim = 0.0
        if (not self.streaming or self.stage.is_set()) and self.motion.fold:
            var l2 = fabs(self.target - self.h)
            var riding = self.lift.kind == LiftKind.Riding
            var depth = 2.5 * l2 if self.linear_edge else 1.5 * l2
            var faim: Float32 = 0.0
            if l2 > 0.25 and not riding:
                var fe = self.motion.feather.value() if self.motion.feather else edge.mask_max
                faim = fmin(fe, depth)
            if faim <= self.mask or self.linear_edge:
                self.mask = faim
            else:
                self.mask = fmin(self.mask + FOLD_FEATHER_GROW * dt, faim)
        elif aim > self.mask:
            if self.streaming or self.paced():
                var dh = fmax(self.h - prev_h, 0.0)
                self.mask = fmin(self.mask + fmin(dh, CAP_MASK_GROW * dt), aim)
            else:
                self.mask = aim if self.linear_edge else fmin(self.mask + CAP_MASK_GROW * dt, aim)
        else:
            var shrink = edge.shrink * 0.4 if (self.streaming and left > 0.5) else edge.shrink
            self.mask = fmax(self.mask - shrink * dt, aim)
        if not self.pace.climbing and (bits(self.raw_rate) | bits(self.rate)) != 0:
            self.raw_rate *= exp(-dt / PACE_TAU_RATE)
            self.rate += (self.raw_rate - self.rate) * (1.0 - exp(-dt / PACE_TAU_SMOOTH))
        if not self.moving():
            self.finish_at_rest(target64)

    # ------------------------------------------------------------ pace.rs

    def paced(self) -> Bool:
        return self.pace.climbing

    def superseded(self) -> Bool:
        return self.pace.climbing and self.pace.superseded

    def set_superseded(mut self, superseded: Bool):
        if self.pace.climbing:
            self.pace.superseded = not self.streaming and superseded

    def arrival_rates(self) -> Tuple[Float32, Float32]:
        return (self.raw_rate, self.rate)

    def reset_pace(mut self):
        self.pace = Pace()
        self.rate = 0.0
        self.raw_rate = 0.0
        self.a = 0.0
        self.rest_age = 0.0
        self.rested_at = None

    def begin_pace(mut self):
        if not self.pace.climbing:
            var restart: Float32 = PACE_RESTART_DECAY if self.h <= 1e-4 else Float32(0.0)
            self.pace = Pace()
            self.pace.climbing = True
            self.pace.restart = restart
        else:
            self.pace.superseded = False

    def is_deferred_stage(self) -> Bool:
        return self.streaming and self.stage.is_set() and self.motion.fold and not self.motion.shut

    def activate_deferred_stream(mut self):
        self.begin_pace()
        self.motion = Motion()

    def restarted(self, h: Float32) -> GrowTrack:
        var t = GrowTrack.settled(h)
        t.streaming = self.streaming
        t.whole = self.whole
        if self.streaming:
            t.motion = Motion()
        elif self.motion.fold:
            t.motion = Motion.Fold(self.motion.spring, self.motion.feather, self.motion.limit, False)
        else:
            t.motion = self.motion
        return t^

    def land_stage(mut self, target64: Float64):
        self.restore += self.lift_amount()
        self.lift = Lift.NoLift()
        self.lift_cap = None
        self.set_exact_h(target64)
        self.v = 0.0
        self.a = 0.0
        self.rest_age = 0.0
        self.stage = Stage.Free()
        self.stage_lift_start = None
        if self.streaming and self.motion.fold:
            self.mask = 0.0
            self.activate_deferred_stream()

    def finish_at_rest(mut self, target64: Float64):
        var landed_stage = self.stage.is_set()
        if landed_stage:
            self.restore += self.lift_amount()
            self.lift = Lift.NoLift()
            self.lift_cap = None
            self.stage = Stage.Free()
            self.stage_lift_start = None
        self.set_exact_h(target64)
        self.v = 0.0
        self.a = 0.0
        if not self.shut():
            self.lift = Lift.NoLift()
            self.lift_cap = None
        if landed_stage and self.streaming and self.motion.fold:
            self.activate_deferred_stream()
        elif not self.streaming:
            self.reset_pace()

    def set_stage_free(mut self):
        if not self.stage.is_set():
            return
        self.stage = Stage.Free()
        self.stage_lift_start = None
        if self.lift.kind == LiftKind.Easing:
            var at_target = self.lift.a + self.lift.b * self.target
            if not isfinite(at_target) or fabs(at_target) > 1e-4:
                var lift = self.lift_amount()
                var d = self.target - self.h
                var ok = False
                if lift > 1e-4 and fabs(d) >= 1e-4:
                    var na = lift * self.target / d
                    var nb = -lift / d
                    if isfinite(na) and isfinite(nb):
                        ok = True
                        self.lift = Lift.Easing(na, nb)
                if not ok:
                    self.lift = Lift.NoLift()
                self.lift_cap = Optional[Float32](lift) if (ok and d < 0.0) else None

    def retarget_deferred_stage(mut self, target: Float32, lift: Float32) -> Bool:
        var stop = self.stop_at()
        if not stop:
            return False
        var aim = stop.value()
        if target < aim or self.h > aim:
            return False
        var has_anchor = False
        var anchor_start: Float32 = 0.0
        var anchor_lift: Float32 = 0.0
        if self.stage_lift_start:
            var base_start = self.stage_lift_start.value()
            has_anchor = True
            if self.h < base_start and lift <= 1.0 / 64.0:
                anchor_start = fmin(base_start, aim)
                anchor_lift = 0.0
            else:
                anchor_start = self.h
                anchor_lift = lift
        elif self.lift.kind == LiftKind.Easing:
            has_anchor = True
            anchor_start = self.h
            anchor_lift = lift
        var has_next = False
        var next_lift = Lift.NoLift()
        if has_anchor:
            var end = fmax(target - aim, 0.0)
            var lift_d = aim - anchor_start
            if end <= 1e-4 and anchor_lift <= 1e-4:
                has_next = True
                next_lift = Lift.NoLift()
            elif lift_d > 1e-4:
                var next_b = (end - anchor_lift) / lift_d
                has_next = True
                next_lift = Lift.Easing(anchor_lift - next_b * anchor_start, next_b)
            elif fabs(end - anchor_lift) <= 1e-4:
                has_next = True
                next_lift = Lift.Easing(end, 0.0)
            else:
                return False
        self.target = target
        if has_next:
            self.lift = next_lift
            self.lift_cap = None
        return True

    def set_kind(mut self, streaming: Bool, whole: Bool, glide: Optional[GlideLimit]):
        self.streaming = streaming
        self.whole = whole
        if not self.paced() and self.is_deferred_stage():
            return
        if streaming:
            self.begin_pace()
        var use_glide = Bool(glide) and not streaming
        var shut = self.shut()
        if use_glide:
            var gl = glide.value()
            self.motion = Motion.Fold(gl.glide.spring, gl.glide.feather, gl.limit, shut)
        else:
            self.set_stage_free()
            self.motion = Motion()

    def decay_rest_step(mut self, dt: Float32):
        if not self.paced():
            return
        self.rest_age += dt
        self.pace.quiet = fmin(self.pace.quiet + dt, 10.0)
        if self.pace.cadence.kind == CadenceKind.Following and self.pace.quiet > 0.335:
            self.pace.cadence = Cadence()
        self.raw_rate *= exp(-dt / PACE_TAU_RATE)
        var unbiased_raw = self.raw_rate / rate_bias(self.pace.active)
        self.rate += (unbiased_raw - self.rate) * (1.0 - exp(-dt / PACE_TAU_SMOOTH))

    def advance_rest(mut self, idle_dt: Float32):
        if not self.paced() or self.moving() or not isfinite(idle_dt) or idle_dt <= 0.0:
            return
        var stepped = fmin(idle_dt, 4.0)
        var whole = floor(stepped / SUBSTEP + 1e-4)
        var rem = stepped - whole * SUBSTEP
        for _ in range(Int(UInt32(whole))):
            self.decay_rest_step(SUBSTEP)
        if rem > 1e-6:
            self.decay_rest_step(rem)
        if idle_dt > 4.0:
            self.decay_rest_step(idle_dt - 4.0)

    def brake_rewrap(mut self, dt: Float32, spring: Spring, h64: Float64, target64: Float64):
        self.rest_age = 0.0
        var rem_t = target64 - h64
        var ov = spring.sample(Float32(-rem_t), self.v, 0.0, dt)
        var lim = Float64(CAP_MAX * dt)
        var d = dclamp(target64 + Float64(ov[0]) - h64, -lim, lim)
        var landed = d <= rem_t
        self.set_exact_h(target64 if landed else h64 + d)
        self.v = 0.0 if landed else Float32(d / Float64(dt))
        if landed:
            self.a = 0.0
        else:
            self.a = self.a + fclamp(-self.a, -PACE_J_BRAKE * dt, PACE_J_BRAKE * dt)
        self.age += dt

    def climb(mut self, dt: Float32, edge: StreamEdge, superseded_in: Bool):
        if self.pace.climbing and self.pace.cadence.kind == CadenceKind.Following:
            if not superseded_in:
                self.follow_text(dt, edge)
                return
            var lead = self.pace.cadence.lead
            self.pace.cadence = Cadence.Draining(fmin(self.h + lead, self.target))
            self.raw_rate = self.rate * rate_bias(self.pace.active)
        if not self.pace.climbing:
            return
        # 1. arrival-rate filter
        if self.streaming:
            self.pace.active = fmin(self.pace.active + dt, 10.0)
            self.pace.quiet = fmin(self.pace.quiet + dt, 10.0)
        self.raw_rate *= exp(-dt / PACE_TAU_RATE)
        var unbiased_raw = self.raw_rate / rate_bias(self.pace.active)
        self.rate += (unbiased_raw - self.rate) * (1.0 - exp(-dt / PACE_TAU_SMOOTH))
        # 2. landing blend
        self.pace.ended = Float32(0.0) if self.streaming else self.pace.ended + dt
        var boost = fclamp(self.pace.restart / PACE_RESTART_DECAY, 0.0, 1.0)
        self.pace.restart = fmax(self.pace.restart - dt, 0.0)
        var superseded = not self.streaming and superseded_in
        self.pace.superseded = superseded
        var ramp: Float32 = 0.016 if superseded else PACE_LAND_RAMP
        var u = fclamp(self.pace.ended / ramp, 0.0, 1.0)
        var lambda_ = u * u * (3.0 - 2.0 * u)
        # 3. edge limits
        var full_line_feather = not edge.line_lag and edge.clip and edge.mask_max > 0.0
        var edge_trail: Float32
        if edge.trail > 0.0:
            edge_trail = edge.trail
        elif full_line_feather:
            edge_trail = fclamp(edge.mask_max * 0.75, 7.5, 24.0)
        else:
            edge_trail = 0.0
        var edge_accel: Float32
        if edge.accel > 0.0:
            edge_accel = edge.accel
        elif full_line_feather:
            edge_accel = 1100.0
        else:
            edge_accel = 0.0
        var mboost = mount_boost(self.h, boost)
        var a_up: Float32 = PACE_A_UP
        if not superseded and edge_accel > 0.0:
            a_up = edge_accel + fmax(3200.0 - edge_accel, 0.0) * mboost
        var a_brake: Float32 = PACE_A_BRAKE
        if not superseded and edge_accel > 0.0:
            a_brake = fmax(a_up * 1.6, 2200.0)
        var j_up: Float32 = PACE_J_UP
        if not superseded and edge_accel > 0.0:
            j_up = fmin(a_up * 24.0, PACE_J_UP)
        var j_brake: Float32 = PACE_J_BRAKE
        if not superseded and edge_accel > 0.0:
            j_brake = fmin(a_brake * 36.0, PACE_J_BRAKE)
        var a_stop = a_brake * 0.72
        var beta = (a_stop * a_stop) / j_brake
        var rc = fmin(self.rate, PACE_V_MAX)
        var s_env = (rc * rc) / (2.0 * a_stop) + (rc * a_stop) / (2.0 * j_brake)
        # 4. cushion
        var c_base: Float32 = edge_trail if edge_trail > 0.0 else PACE_C_BASE
        var c_cap = fmax(PACE_C_CAP, c_base * 1.6)
        var paused = fclamp((self.pace.quiet - 0.305) / 0.04, 0.0, 1.0)
        var use_short: Float32 = Float32(1.0) if edge_trail > 0.0 else paused
        var short_cap = fmax(self.target - 16.0, self.target * 0.25)
        var raw_c0 = fmin(c_base * (rc / (rc + PACE_R_0)) + PACE_K_ENV * s_env, c_cap)
        var c0 = raw_c0 + (fmin(raw_c0, short_cap) - raw_c0) * use_short
        var c_eff = c0 * (1.0 - lambda_)
        var v_ff = rc * (1.0 - lambda_)
        # 5. reference
        var h_z: Float32
        if self.a > 0.0:
            var t0 = self.a / j_brake
            h_z = self.h + self.v * t0 + (self.a * self.a * self.a) / (6.0 * j_brake * j_brake)
        else:
            h_z = self.h
        var rem = Float32(fmax_d(Float64(self.target) - self.exact_h(), 0.0))
        var d_stop = fmax(self.target - h_z, 0.0)
        var v_parab = (sqrt(beta * beta + 8.0 * a_stop * d_stop) - beta) * 0.5
        var k_app: Float32
        if superseded:
            k_app = 20.0
        elif edge_accel > 0.0:
            k_app = 13.5
        else:
            k_app = 16.0 + 24.0 * lambda_
        var v_stop: Float32
        if d_stop < (2.0 * a_stop / (k_app * k_app)):
            v_stop = fmin(v_parab, k_app * d_stop + 0.5)
        else:
            v_stop = v_parab
        var short_pull = (1.0 - fclamp((self.target - 22.0) / 18.0, 0.0, 1.0)) * use_short
        var k_p_max: Float32 = PACE_K_P_TRAIL if edge_trail > 0.0 else PACE_K_P_STREAM
        var k_floor = 2.0 + (k_p_max - 2.0) * fmax(boost, short_pull)
        var idle_pull = (1.0 - fclamp(rc / 18.0, 0.0, 1.0)) * use_short
        var short_gain: Float32 = 3.0 if edge_trail > 0.0 else Float32(14.0)
        var creep_floor = (1.45 + (k_p_max - 1.45) * boost) + 4.2 * idle_pull * idle_pull + short_gain * short_pull
        var k_stream = fclamp(rc / 5.0, k_floor, k_p_max)
        var v_c = fmax(v_ff, creep_floor * c_eff)
        var v_stream: Float32
        if rem >= c_eff:
            v_stream = v_c + k_stream * (rem - c_eff)
        elif c_eff > 1e-5:
            v_stream = v_c * (rem / c_eff)
        else:
            v_stream = 0.0
        var v_land: Float32
        if superseded:
            v_land = fmax(26.0 * rem, fmax(rc, self.v))
        elif edge_accel > 0.0:
            v_land = fmin(15.0 * rem, fmax(fmax(rc, self.v), 9.5 * rem))
        else:
            v_land = PACE_K_P_LAND * rem
        var v_track = v_stream * (1.0 - lambda_) + v_land * lambda_
        var v_ref = fmin(fmin(v_track, v_stop), PACE_V_MAX)
        # 6. integrate
        var a_cmd = fclamp(PACE_K_V * (v_ref - self.v), -a_brake, a_up)
        self.a += fclamp(a_cmd - self.a, -j_brake * dt, j_up * dt)
        var v_next = self.v + self.a * dt
        if v_next <= 0.0:
            self.v = 0.0
            self.a = 0.0
        else:
            self.v = v_next
        var next_h = self.exact_h() + Float64(self.v) * Float64(dt)
        if next_h >= Float64(self.target):
            self.set_exact_h(Float64(self.target))
            self.v = 0.0
            self.a = 0.0
        else:
            self.set_exact_h(next_h)
        self.age += dt

    # ------------------------------------------------------------ cadence.rs

    def observe_text(mut self, now: Float64, height: Float32, clearance: Optional[Float32]):
        if not self.pace.climbing:
            return
        var added = height - self.target
        if self.pace.cadence.kind == CadenceKind.Following:
            var space = self.pace.cadence.space
            var lead = self.pace.cadence.lead
            if (not clearance) or clearance.value() < space or added < -0.01:
                self.pace.cadence = Cadence.Draining(fmin(self.h + lead, self.target))
                self.raw_rate = self.rate * rate_bias(self.pace.active)
        if self.pace.cadence.kind == CadenceKind.Draining:
            if self.pace.cadence.bottom > self.h and height > self.h:
                return
            self.pace.cadence = Cadence()
        if not (Bool(clearance) and height >= 1.0 and added >= -0.01):
            self.pace.cadence = Cadence()
            return
        var space = clearance.value()
        if not self.streaming or added < 8.0:
            return
        var sample = Cadence.Sampling(now, now, height)
        var kind = self.pace.cadence.kind
        if kind == CadenceKind.Off or kind == CadenceKind.Draining:
            self.pace.cadence = sample
        elif kind == CadenceKind.Sampling:
            var previous = self.pace.cadence.previous
            var last = self.pace.cadence.last
            var base = self.pace.cadence.base
            var age = fmax_d(now - previous, 0.0)
            var window: Float64 = 0.335 if previous == last else 0.410
            if age < window:
                self.rate = fmax(self.v, 90.0)
                self.pace.cadence = Cadence.Following(last, now, height - base, Float32(age), 0.0, 0.0, space)
            else:
                self.pace.cadence = Cadence.Sampling(last, now, self.target)
        else:
            var previous = self.pace.cadence.previous
            var last = self.pace.cadence.last
            var lead = self.pace.cadence.lead
            if (now - last > 0.335 or now - previous > 0.410) and lead < 0.01:
                self.raw_rate = self.v * rate_bias(self.pace.active)
                self.rate = self.v
                self.pace.cadence = sample
            else:
                if now - last > 0.46:
                    self.pace.cadence.distance = 0.0
                    self.pace.cadence.elapsed = 0.17
                    self.rate = self.v
                self.pace.cadence.previous = last
                self.pace.cadence.last = now
                self.pace.cadence.distance += added

    def text_lead(self) -> Float32:
        var extra: Float32 = 0.0
        if self.pace.climbing and self.pace.cadence.kind == CadenceKind.Following:
            extra = self.pace.cadence.lead
        elif self.pace.climbing and self.pace.cadence.kind == CadenceKind.Draining:
            extra = self.pace.cadence.bottom - self.h
        return fmax(fmin(extra, self.target - self.h), 0.0)

    def text_feather(self, depth: Float32) -> Float32:
        var speed = fmax(self.rate, self.v * 0.65)
        var t = fclamp((speed - 35.0) / 160.0, 0.0, 1.0)
        return fmin(4.0, depth) + fmax(depth - 4.0, 0.0) * t * t * (3.0 - 2.0 * t)

    def follow_text(mut self, dt: Float32, edge: StreamEdge):
        var remaining = Float32(Float64(self.target) - self.exact_h())
        if not (self.pace.climbing and self.pace.cadence.kind == CadenceKind.Following):
            return
        self.pace.active = fmin(self.pace.active + dt, 10.0)
        self.pace.quiet += dt
        self.pace.cadence.elapsed += dt
        if self.pace.cadence.elapsed > 0.80:
            self.pace.cadence.distance *= 0.80 / self.pace.cadence.elapsed
            self.pace.cadence.elapsed = 0.80
        var arrival = fmin(self.pace.cadence.distance / fmax(self.pace.cadence.elapsed, 0.16), 760.0)
        self.rate += (arrival - self.rate) * (1.0 - exp(-dt / 0.065))
        self.raw_rate *= exp(-dt / PACE_TAU_RATE)
        var cruising = fmax(self.rate + 1.6 * (remaining + 17.0 - self.rate * 0.108), 3.5 * remaining)
        var landing = not self.streaming or self.pace.quiet > 0.235
        self.pace.cadence.braking += ((Float32(1.0) if landing else Float32(0.0)) - self.pace.cadence.braking) * (1.0 - exp(-dt / 0.030))
        var braking = self.pace.cadence.braking
        var decel: Float32 = 2200.0
        var knee = decel * (0.064 - 0.009 * braking)
        var safe = sqrt(knee * knee + 2.0 * decel * remaining) - knee
        var finish = fmax(fmax(self.v, 1.06 * self.rate), fmin(3.5 * remaining, 80.0))
        var desired = fmin(fmin(cruising + (finish - cruising) * braking, safe), 870.0)
        var pickup: Float32 = fmin(edge.accel, 1270.0) if edge.accel > 0.0 else Float32(1270.0)
        var goal = fmin(9.0 * (desired - self.v), pickup)
        if self.v > safe:
            goal = fmin(goal, 45.0 * (safe - self.v))
        if landing:
            goal = fmin(goal, 7.0 * remaining)
        self.a += (fmax(goal, -decel) - self.a) * (1.0 - exp(-dt / 0.016))
        self.v = fmax(self.v + self.a * dt, 0.0)
        var dy = fmin(self.v * dt, remaining)
        var space = self.pace.cadence.space
        var extra = fmin(fclamp((self.v - 110.0) * 0.052, 0.0, fmin(space, 10.0)), 0.9 * remaining)
        var growth = (extra - self.pace.cadence.lead) * (1.0 - exp(-dt / 0.036))
        self.pace.cadence.lead = fmin(self.pace.cadence.lead + fclamp(growth, -0.85 * dy, 0.65 * dy), remaining - dy)
        self.age += dt
        self.set_exact_h(fmin_d(self.exact_h() + Float64(dy), Float64(self.target)))


def fmax_d(a: Float64, b: Float64) -> Float64:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a > b else b


def fmin_d(a: Float64, b: Float64) -> Float64:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a < b else b
