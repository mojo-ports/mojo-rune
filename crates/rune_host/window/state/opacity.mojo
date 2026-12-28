# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/opacity.rs
# (re-exports crates/rune-el/src/window/opacity.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Window opacity state machine, sanitization, and closed-form spring/tween stepping.

Deviations from Rust:
- `f64` times are `Float64` seconds; `Option<T>` is `Optional[T]`.
- `OpacityTrack` is a struct with a `is_spring` flag: the Spring and Tween variants share the
  fields they need (Mojo 1.3 has no payload enums; the unused fields hold neutral values).
- The `Bound` live binding (`bind`, `poll_binding`, the pulse, `tween_active`, `take_wake`,
  `has_pending_live`, `set_wake_visible`) is deferred: it needs rune_core `Bound` reads plus the
  `Wake`/`Subscription` thread machinery. Without a binding, `target`, `is_animating` and `land`
  read only the spring/tween track.
- The `XOR` encoding of `NativeWindow::opacity_xor` is kept as a pure function pair.
- The wasm32 split is dropped: the port targets native platforms only."""

from std.math import floor, isfinite, isnan
from std.memory import bitcast
from rune_motion.spring import Spring
from rune_motion.easing import Easing
from rune_motion.curve import Curve, Anim
from rune_motion.tokens import DEFAULT as DEFAULT_MOTION


# Settle threshold matching `PropClass::Opacity.eps()`: 1/1024.
comptime OPACITY_EPSILON: Float32 = 1.0 / 1024.0
# Minimal non-zero alpha used on macOS to lift WindowServer's alpha-zero occlusion: 1/1024.
comptime OPACITY_WAKE_FLOOR: Float32 = 1.0 / 1024.0


def clamp_opacity(opacity: Float32) -> Float32:
    """Clamps opacity into [0, 1]: NaN and +inf -> 1, -inf and -0 -> 0."""
    if isnan(opacity) or opacity >= 1.0:
        return 1.0
    if opacity <= 0.0:
        return 0.0
    return opacity


def opacity_to_alpha_u8(opacity: Float32) -> UInt8:
    """A window opacity scalar as a rounded 8-bit alpha byte in 0..=255."""
    return UInt8(Int(floor(clamp_opacity(opacity) * 255.0 + 0.5)))


def encode_opacity_xor(opacity: Float32) -> UInt32:
    """Encodes a clamped opacity into `NativeWindow::opacity_xor` bits (1.0 -> 0)."""
    return bitcast[DType.uint32](clamp_opacity(opacity)) ^ bitcast[DType.uint32](Float32(1.0))


def decode_opacity_xor(raw: UInt32) -> Float32:
    """Decodes `opacity_xor` bits back into a clamped opacity (0 -> 1.0)."""
    return clamp_opacity(bitcast[DType.float32](raw ^ bitcast[DType.uint32](Float32(1.0))))


struct OpacityRequest(Copyable, ImplicitlyCopyable):
    """A resolved window opacity request queued from `Tx::set_window_opacity`."""

    var target: Float32
    var has_spring: Bool
    var spring: Spring

    def __init__(out self, opacity: Float32, spring: Optional[Spring]):
        self.target = clamp_opacity(opacity)
        self.has_spring = False
        self.spring = Spring.NONE()
        if spring and spring.value() != Spring.NONE():
            self.has_spring = True
            self.spring = spring.value()


def resolve_tx_opacity_spring(
    snaps: Bool,
    reduced_motion: Bool,
    motion: Optional[Spring],
    color_motion: Optional[Spring],
) -> Optional[Spring]:
    """The spring for `Tx::set_window_opacity`: `motion`, else `color_motion`, else the default
    motion. `snaps` (`Tx::instant`), Reduce Motion, and `Spring::NONE` give None."""
    if snaps or reduced_motion:
        return None
    var spring: Spring
    if motion:
        spring = motion.value()
    elif color_motion:
        spring = color_motion.value()
    else:
        spring = DEFAULT_MOTION()
    if spring == Spring.NONE():
        return None
    return Optional[Spring](spring)


def should_land_opacity_on_occlude(current: Float32, target: Float32, animating: Bool) -> Bool:
    """Whether `Occluded(true)` should snap an active opacity fade. An upward fade out of 0 is
    kept, so WindowServer sees the lift."""
    return animating and not (current <= OPACITY_WAKE_FLOOR and target > current)


struct OpacityTrack(Copyable, Movable):
    """A spring track (`is_spring`) or a tween track. Fields the variant does not use hold
    neutral values."""

    var is_spring: Bool
    var spring: Spring
    var easing: Easing
    var duration: Float32
    var start: Float64
    var from_value: Float32
    var velocity: Float32
    var to_value: Float32
    var end: Float64

    def __init__(
        out self,
        is_spring: Bool,
        spring: Spring,
        var easing: Easing,
        duration: Float32,
        start: Float64,
        from_value: Float32,
        velocity: Float32,
        to_value: Float32,
        end: Float64,
    ):
        self.is_spring = is_spring
        self.spring = spring
        self.easing = easing^
        self.duration = duration
        self.start = start
        self.from_value = from_value
        self.velocity = velocity
        self.to_value = to_value
        self.end = end

    @staticmethod
    def from_spring(
        spring: Spring, now: Float64, from_value: Float32, velocity: Float32, to_value: Float32, eps: Float32
    ) -> Optional[OpacityTrack]:
        if spring == Spring.NONE():
            return None
        var vel = velocity if isfinite(velocity) else Float32(0.0)
        var settle = spring.settling_duration_from(from_value, vel, to_value, eps)
        if settle > 0.0:
            return Optional[OpacityTrack](
                OpacityTrack(True, spring, Easing.ease_in_out(), 0.0, now, from_value, vel, to_value, now + Float64(settle))
            )
        return None

    @staticmethod
    def from_anim(anim: Anim, now: Float64, from_value: Float32, velocity: Float32, to_value: Float32) -> Optional[OpacityTrack]:
        var eps = OPACITY_EPSILON
        if anim.rest_within and isfinite(anim.rest_within.value()) and anim.rest_within.value() > 0.0:
            eps = anim.rest_within.value()
        var delay: Float32 = 0.0
        if isfinite(anim.delay) and anim.delay > 0.0:
            delay = anim.delay
        var start = now + Float64(delay)
        var curve = anim.curve.copy()
        match curve:
            case Curve.Spring(s):
                return OpacityTrack.from_spring(s, start, from_value, velocity, to_value, eps)
            case Curve.Tween(d, e):
                if isfinite(d) and d > 0.0 and abs(from_value - to_value) > eps:
                    return Optional[OpacityTrack](
                        OpacityTrack(False, Spring.NONE(), e.copy(), d, start, from_value, 0.0, to_value, 0.0)
                    )
                return None
            case Curve.Hermite(d, _):
                if isfinite(d) and d > 0.0 and abs(from_value - to_value) > eps:
                    return Optional[OpacityTrack](
                        OpacityTrack(False, Spring.NONE(), Easing.ease_in_out(), d, start, from_value, 0.0, to_value, 0.0)
                    )
                return None
            case _:
                return None

    def to(self) -> Float32:
        return self.to_value

    def sample(self, now: Float64) -> Tuple[Float32, Float32]:
        if self.is_spring:
            if now <= self.start:
                return (self.from_value, self.velocity)
            if now >= self.end:
                return (self.to_value, 0.0)
            return self.spring.sample(self.from_value, self.velocity, self.to_value, Float32(now - self.start))
        if now <= self.start:
            return (self.from_value, 0.0)
        var t = min(Float32(now - self.start) / self.duration, Float32(1.0))
        if t >= 1.0:
            return (self.to_value, 0.0)
        var ys = self.easing.eval_with_slope(t)
        var delta = self.to_value - self.from_value
        return (self.from_value + delta * ys[0], delta * ys[1] / self.duration)

    def done(self, now: Float64) -> Bool:
        if self.is_spring:
            return now >= self.end
        return now >= self.start + Float64(self.duration)


struct WindowOpacity(Movable, Defaultable):
    """Per-window opacity state machine. `animating` says whether `track` is in flight; otherwise
    the value is `current`. Live-binding state is deferred (see the module note)."""

    var current: Float32
    var animating: Bool
    var track: OpacityTrack
    var dirty_native: Bool
    var touched: Bool
    var last_step: Optional[Float64]

    def __init__(out self):
        self.current = 1.0
        self.animating = False
        self.track = OpacityTrack(False, Spring.NONE(), Easing.ease_in_out(), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        self.dirty_native = False
        self.touched = False
        self.last_step = None

    def value(self) -> Float32:
        return self.current

    def is_touched(self) -> Bool:
        return self.touched

    def is_zero_alpha(self) -> Bool:
        return self.current <= 0.0

    def target(self) -> Float32:
        """Where the value is heading: the track's end while animating, else the current value."""
        if self.animating:
            return self.track.to()
        return self.current

    def is_animating(self) -> Bool:
        return self.animating

    def mark_native_dirty(mut self):
        if self.touched:
            self.dirty_native = True

    def take_native_dirty(mut self) -> Bool:
        var was = self.dirty_native
        self.dirty_native = False
        return was

    def clamp_step_time(self, now: Float64) -> Float64:
        """Clamps a candidate step time so opacity never samples backward past the last stepped
        instant."""
        if self.last_step:
            var last = self.last_step.value()
            if isnan(now) or now < last:
                return last
        return now

    def raw_state(self, now: Float64) -> Tuple[Float32, Float32]:
        if self.animating:
            return self.track.sample(now)
        return (self.current, 0.0)

    def set(mut self, request: OpacityRequest, now: Float64, reduced_motion: Bool, painting: Bool):
        """Sets the target from a request. A spring that can move it starts a track from where
        the value is now, at its speed; otherwise the value snaps to the target."""
        var first = not self.touched
        self.touched = True
        var target = clamp_opacity(request.target)
        var prev = self.current
        var state = self.raw_state(self.clamp_step_time(now))
        var from_value = state[0]
        var vel = state[1]
        var track_opt: Optional[OpacityTrack] = None
        if request.has_spring and painting and not reduced_motion:
            track_opt = OpacityTrack.from_spring(request.spring, now, from_value, vel, target, OPACITY_EPSILON)
        if track_opt:
            self.track = track_opt.value().copy()
            self.animating = True
            self.current = clamp_opacity(self.track.sample(now)[0])
        else:
            self.animating = False
            self.current = target
        if first or self.current != prev:
            self.dirty_native = True

    def apply_anim(
        mut self,
        anim: Optional[Anim],
        now: Float64,
        velocity: Optional[Float32],
        target: Float32,
        reduced: Bool,
        painting: Bool,
    ):
        var to_value = clamp_opacity(target)
        var state = self.raw_state(now)
        var from_value = state[0]
        var vel = state[1]
        if velocity and isfinite(velocity.value()):
            vel = velocity.value()
        var track_opt: Optional[OpacityTrack] = None
        if painting and not reduced and anim:
            track_opt = OpacityTrack.from_anim(anim.value(), now, from_value, vel, to_value)
        if track_opt:
            self.track = track_opt.value().copy()
            self.animating = True
            self.current = clamp_opacity(self.track.sample(now)[0])
        else:
            self.animating = False
            self.current = to_value

    def step(mut self, now: Float64, reduced_motion: Bool, painting: Bool) -> Optional[Float32]:
        """Advances the value to `now`. Returns the new value when the native window needs it
        (changed, or marked dirty since the last step)."""
        var t = self.clamp_step_time(now)
        if not self.touched:
            return None
        self.last_step = Optional[Float64](t)
        var prev = self.current
        if self.animating:
            if reduced_motion or not painting or self.track.done(t):
                self.current = self.track.to()
                self.animating = False
            else:
                self.current = clamp_opacity(self.track.sample(t)[0])
        var dirty = self.take_native_dirty()
        if dirty or self.current != prev:
            return Optional[Float32](self.current)
        return None

    def land(mut self) -> Optional[Float32]:
        """Snaps an in-flight track to its end (`Occluded` landing). Returns the value when the
        native window needs it."""
        var prev = self.current
        if self.animating:
            self.current = self.track.to()
            self.animating = False
        var dirty = self.take_native_dirty()
        if dirty or self.current != prev:
            return Optional[Float32](self.current)
        return None
