# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/track.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Timed keyframe tracks: `Track[T]`, keyframe curves (`TrackEasing`), `TrackKey[T]`.

Deviations: Rust `Track<T>` holds a `head` plus a `tail` vector; here one `keys` list holds all
keyframes (head is `keys[0]`) and a constant track is `const_value` with an empty `keys`.
Rust's `VectorLerp` trait cannot be implemented for `rune_shape::Path` from this crate (Mojo 1.3 has
no retroactive conformance), so sampling is provided per value type: `sample_path` in
morph/mod.mojo for `Path` here, and f32/Color/Transform2D/Gradient lerps (`sample` on `Track`) wait for
steps 78.3 and later.

`TrackActivity`, `track_activity_at`, `track_is_constant` and `track_from_keys` are ported for value
types with `==` (`T: Equatable`). `Track[Path]` is not `Equatable` (rune_shape gives it only `__eq__`), so
morph/mod.mojo runs these helpers on a `PathValue` copy of the track (`path_track_activity_at`).
"""

from std.math import isfinite, isnan
from rune_core.color import Color
from rune_motion.easing import Easing
from rune_motion.spring import Spring

comptime TIME_EPS: Float64 = 1e-9


def f32_time_eps(reference: Float64) -> Float64:
    """Tolerance absorbing f32-to-f64 rounding on key time comparisons at any magnitude."""
    var a = reference
    if a < 0.0:
        a = -a
    var v = a * 1e-7
    if v < 1e-7:
        return 1e-7
    return v


def norm_time(time: Float32) -> Float32:
    if isfinite(time) and time > 0.0:
        return time
    return 0.0


def norm_time_f64(time_secs: Float64) -> Float64:
    if isfinite(time_secs) and time_secs > 0.0:
        return time_secs
    return 0.0


union TrackEasing(Copyable):
    """Outgoing curve from one keyframe to the next."""

    case Hold()
    case Linear()
    case Curve(Easing)
    case SpringCurve(Spring)

    def eval(self, u_in: Float64, seg_duration: Float64) -> Float32:
        """Segment progress for local position `u_in` in 0..1 over `seg_duration` seconds."""
        var u = u_in
        if not isfinite(u):
            u = 0.0
        if u < 0.0:
            u = 0.0
        if u > 1.0:
            u = 1.0
        match self:
            case TrackEasing.Hold():
                if u >= 1.0:
                    return 1.0
                return 0.0
            case TrackEasing.Linear():
                return Float32(u)
            case TrackEasing.Curve(easing):
                return easing.eval(Float32(u))
            case TrackEasing.SpringCurve(spring):
                if u <= 0.0:
                    return 0.0
                if u >= 1.0 or not isfinite(seg_duration) or seg_duration <= 0.0:
                    return 1.0
                return spring.sample(0.0, 0.0, 1.0, Float32(u * seg_duration))[0]

    def is_hold(self) -> Bool:
        match self:
            case TrackEasing.Hold():
                return True
            case _:
                return False


struct TrackKey[T: Copyable & Deinitable](Copyable):
    """One timed keyframe. `time` is seconds (>= 0); `easing` is the curve to the next key."""

    var time: Float32
    var value: Self.T
    var easing: TrackEasing

    def __init__(out self, time: Float32, var value: Self.T, var easing: TrackEasing):
        self.time = time
        self.value = value^
        self.easing = easing^


struct Track[T: Copyable & Deinitable](Copyable):
    """Constant value or non-empty keyframe list sorted by time (ties keep insertion order)."""

    var const_value: Optional[Self.T]
    var keys: List[TrackKey[Self.T]]

    def __init__(out self, var const_value: Optional[Self.T], var keys: List[TrackKey[Self.T]]):
        self.const_value = const_value^
        self.keys = keys^

    @staticmethod
    def constant(var value: Self.T) -> Self:
        """A track holding `value` forever."""
        return Self(Optional[Self.T](value^), List[TrackKey[Self.T]]())

    @staticmethod
    def at(time: Float32, var value: Self.T) -> Self:
        """A keyframed track whose first keyframe is at `time` seconds."""
        var keys = List[TrackKey[Self.T]]()
        keys.append(TrackKey[Self.T](norm_time(time), value^, TrackEasing.Linear()))
        return Self(Optional[Self.T](None), keys^)

    def as_constant(self) -> Optional[Self.T]:
        """The constant value, or None for a keyframed track."""
        return self.const_value.copy()

    def key_count(self) -> Int:
        """Number of keyframes (0 for a constant track)."""
        return len(self.keys)

    def duration(self) -> Float32:
        """Time of the last keyframe in seconds (0 for constant tracks)."""
        if len(self.keys) == 0:
            return 0.0
        return self.keys[len(self.keys) - 1].time

    def to(var self, time: Float32, var value: Self.T, var easing: TrackEasing) -> Self:
        """Appends a keyframe reached from the previous one with `easing`.

        A constant track is first anchored at `t = 0.0`. Same-time keys go after existing ones.
        """
        if self.const_value:
            var prev = self.const_value.value().copy()
            var keys = List[TrackKey[Self.T]]()
            keys.append(TrackKey[Self.T](0.0, prev^, easing^))
            keys.append(TrackKey[Self.T](norm_time(time), value^, TrackEasing.Linear()))
            return Self(Optional[Self.T](None), keys^)
        var n = len(self.keys)
        var pos = _plan_insert_pos[Self.T](self.keys, n, time)
        var t = norm_time(time)
        var key = TrackKey[Self.T](t, value^, TrackEasing.Linear())
        if pos == 0:
            self.keys.insert(0, key^)
        else:
            if pos == 1:
                self.keys[0].easing = easing.copy()
            else:
                self.keys[pos - 1].easing = easing.copy()
            self.keys.insert(pos, key^)
        return self^

    def linear(var self, time: Float32, var value: Self.T) -> Self:
        return self^.to(time, value^, TrackEasing.Linear())

    def eased(var self, time: Float32, var value: Self.T, var easing: Easing) -> Self:
        return self^.to(time, value^, TrackEasing.Curve(easing^))

    def spring(var self, time: Float32, var value: Self.T, var spring: Spring) -> Self:
        return self^.to(time, value^, TrackEasing.SpringCurve(spring^))

    def hold(var self, time: Float32, var value: Self.T) -> Self:
        return self^.to(time, value^, TrackEasing.Hold())


def _plan_insert_pos[T: Copyable & Deinitable](keys: List[TrackKey[T]], n: Int, time: Float32) -> Int:
    """Insert position keeping keys sorted: after every key with time <= `time`."""
    var t = norm_time(time)
    if n == 0:
        return 0
    if t >= keys[n - 1].time:
        return n
    var lo = 0
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if keys[mid].time <= t:
            lo = mid + 1
        else:
            hi = mid
    return lo


def last_active_key[T: Copyable & Deinitable](keys: List[TrackKey[T]], t: Float64) -> Int:
    """Last key index whose time is `<= t + f32_time_eps(key time)` (0 when there is one key)."""
    var n = len(keys)
    if n <= 1:
        return 0
    var lo = 1
    var hi = n
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var kt = Float64(keys[mid].time)
        if kt <= t + f32_time_eps(kt):
            lo = mid + 1
        else:
            hi = mid
    return lo - 1


struct TrackActivity(Copyable):
    """Whether a track is changing at a time, resting on a flat hold, or static for good.

    `kind`: 0 static, 1 hold until `until` seconds, 2 changing (Rust `Static`, `HoldUntil`, `Changing`).
    """

    var kind: Int
    var until: Float64

    def __init__(out self, kind: Int, until: Float64):
        self.kind = kind
        self.until = until

    @staticmethod
    def static_activity() -> Self:
        return Self(0, 0.0)

    @staticmethod
    def hold_until(t: Float64) -> Self:
        return Self(1, t)

    @staticmethod
    def changing() -> Self:
        return Self(2, 0.0)

    def merge(self, other: Self, forward: Bool) -> Self:
        """Combines two activities: any change wins, holds keep the earlier (forward) or later wake."""
        if self.kind == 2 or other.kind == 2:
            return Self.changing()
        if self.kind == 1 and other.kind == 1:
            if forward:
                return Self.hold_until(min(self.until, other.until))
            return Self.hold_until(max(self.until, other.until))
        if self.kind == 1:
            return self.copy()
        if other.kind == 1:
            return other.copy()
        return Self.static_activity()


def _key_eq[T: Copyable & Deinitable & Equatable](keys: List[TrackKey[T]], a: Int, b: Int) -> Bool:
    return keys[a].value == keys[b].value


def _scan_backward_change[T: Copyable & Deinitable & Equatable](
    keys: List[TrackKey[T]], start: Int, held: Int
) -> TrackActivity:
    var idx = start
    while idx > 0:
        if not _key_eq(keys, idx - 1, held) or not _key_eq(keys, idx, held):
            return TrackActivity.hold_until(Float64(keys[idx].time))
        idx -= 1
    return TrackActivity.static_activity()


def track_is_constant[T: Copyable & Deinitable & Equatable](track: Track[T]) -> Bool:
    """True when the track gives the same value at every timestamp."""
    if track.const_value:
        return True
    var n = len(track.keys)
    for i in range(1, n):
        if not _key_eq(track.keys, 0, i):
            return False
    return True


def track_activity_at[T: Copyable & Deinitable & Equatable](
    track: Track[T], time_secs: Float64, forward: Bool
) -> TrackActivity:
    """Port of Rust `Track::activity_at`: changing, flat-hold until a wake time, or static."""
    if track.const_value:
        return TrackActivity.static_activity()
    var n = len(track.keys)
    if n < 2:
        return TrackActivity.static_activity()
    if track_is_constant(track):
        return TrackActivity.static_activity()
    var keys = track.keys.copy()
    var first_t = Float64(keys[0].time)
    var last_t = Float64(keys[n - 1].time)
    var t = norm_time_f64(time_secs)

    if forward:
        if t + f32_time_eps(first_t) < first_t:
            return TrackActivity.hold_until(first_t)
        if t + f32_time_eps(last_t) >= last_t:
            return TrackActivity.static_activity()
        var seg = last_active_key(keys, t)
        if seg + 1 >= n:
            return TrackActivity.static_activity()
        var t0 = Float64(keys[seg].time)
        var t1 = Float64(keys[seg + 1].time)
        if not _key_eq(keys, seg, seg + 1):
            var k0_easing = keys[seg].easing.copy()
            match k0_easing:
                case TrackEasing.Hold():
                    return TrackActivity.hold_until(t1)
                case TrackEasing.Curve(easing):
                    var span = t1 - t0
                    if span > TIME_EPS:
                        var u = (t - t0) / span
                        if u < 0.0:
                            u = 0.0
                        if u > 1.0:
                            u = 1.0
                        var u_end = easing.flat_segment_end(u)
                        if u_end:
                            return TrackActivity.hold_until(t0 + u_end.value() * span)
                    return TrackActivity.changing()
                case _:
                    return TrackActivity.changing()
        var j = seg + 1
        while j + 1 < n:
            if not _key_eq(keys, j, j + 1):
                var wake = Float64(keys[j].time)
                if keys[j].easing.is_hold():
                    wake = Float64(keys[j + 1].time)
                return TrackActivity.hold_until(wake)
            j += 1
        return TrackActivity.static_activity()

    if t > last_t + f32_time_eps(last_t):
        return TrackActivity.hold_until(last_t)
    if t + f32_time_eps(first_t) <= first_t:
        return TrackActivity.static_activity()
    var hi = last_active_key(keys, t)
    var t_hi = Float64(keys[hi].time)
    var eps = f32_time_eps(t_hi)
    if t_hi <= t + eps and t <= t_hi + eps:
        if t_hi <= 0.0 or t <= 0.0:
            return TrackActivity.static_activity()
        var lo = hi
        while lo > 0 and keys[lo - 1].time == keys[hi].time:
            lo -= 1
        if not _key_eq(keys, lo, hi) or (lo > 0 and not _key_eq(keys, lo - 1, hi)):
            return TrackActivity.changing()
        return _scan_backward_change(keys, lo, hi)
    if hi + 1 >= n:
        return TrackActivity.static_activity()
    if not _key_eq(keys, hi, hi + 1) and not keys[hi].easing.is_hold():
        return TrackActivity.changing()
    return _scan_backward_change(keys, hi, hi)


def track_from_keys[T: Copyable & Deinitable](var keys: List[TrackKey[T]]) -> Optional[Track[T]]:
    """Port of Rust `Track::try_from_keys`: drops non-finite times, clamps negative times to 0, sorts
    stably by time. None when no key survives."""
    var kept = List[TrackKey[T]]()
    for i in range(len(keys)):
        var k = keys[i].copy()
        if not isfinite(k.time):
            continue
        if k.time < 0.0:
            k.time = 0.0
        kept.append(k^)
    if len(kept) == 0:
        return None
    # Stable insertion sort by time (ties keep insertion order).
    for i in range(1, len(kept)):
        var j = i
        while j > 0 and kept[j - 1].time > kept[j].time:
            var tmp = kept[j - 1].copy()
            kept[j - 1] = kept[j].copy()
            kept[j] = tmp^
            j -= 1
    return Track[T](Optional[T](None), kept^)


# --- Sampling (78.4). Callers lerp from `sample_step` (Mojo 1.3 has no function-typed parameters here).-

struct SampleStep(Copyable):
    """Either clone keyframe `index` (`seg < 0`) or lerp segment `seg` with local progress `t`."""

    var index: Int
    var seg: Int
    var t: Float32

    def __init__(out self, index: Int, seg: Int, t: Float32):
        self.index = index
        self.seg = seg
        self.t = t


def sample_step[T: Copyable & Deinitable](keys: List[TrackKey[T]], time_secs: Float64) -> SampleStep:
    """Port of `sample_keyframe_action`: which key to clone, or which segment to lerp."""
    var n = len(keys)
    if n <= 1:
        return SampleStep(0, -1, 0.0)
    var t = norm_time_f64(time_secs)
    var first_t = Float64(keys[0].time)
    var last_t = Float64(keys[n - 1].time)
    if t + f32_time_eps(first_t) <= first_t:
        return SampleStep(0, -1, 0.0)
    if t + f32_time_eps(last_t) >= last_t:
        return SampleStep(n - 1, -1, 0.0)
    var seg = last_active_key[T](keys, t)
    if seg + 1 >= n:
        return SampleStep(n - 1, -1, 0.0)
    var t0 = Float64(keys[seg].time)
    var t1 = Float64(keys[seg + 1].time)
    var seg_span = t1 - t0
    if seg_span <= TIME_EPS:
        return SampleStep(seg + 1, -1, 0.0)
    var u = (t - t0) / seg_span
    if u < 0.0:
        u = 0.0
    if u > 1.0:
        u = 1.0
    return SampleStep(0, seg, keys[seg].easing.eval(u, seg_span))


def lerp_f32(a: Float32, b: Float32, t: Float32) -> Float32:
    """`VectorLerp for f32`: exact at `t == 0` and `t == 1`."""
    if not isfinite(t) or t == 0.0:
        return a
    if t == 1.0:
        return b
    return a + (b - a) * t


def _in_srgb_unit(c: Color) -> Bool:
    return c.r >= 0.0 and c.r <= 1.0 and c.g >= 0.0 and c.g <= 1.0 and c.b >= 0.0 and c.b <= 1.0


def _clean_lerp_color(c: Color) -> Color:
    var out = Color()
    out.r = c.r
    out.g = c.g
    out.b = c.b
    out.a = c.a
    if not isfinite(out.r):
        out.r = 1.0 if out.r > 0.0 else 0.0
    if not isfinite(out.g):
        out.g = 1.0 if out.g > 0.0 else 0.0
    if not isfinite(out.b):
        out.b = 1.0 if out.b > 0.0 else 0.0
    if isnan(out.a):
        out.a = 0.0
    out.a = min(max(out.a, Float32(0.0)), Float32(1.0))
    return out


def lerp_color(a: Color, b: Color, t: Float32) -> Color:
    """`VectorLerp for Color`: premultiplied OKLab interpolation (port of `track.rs`)."""
    var c0 = _clean_lerp_color(a)
    var c1 = _clean_lerp_color(b)
    if not isfinite(t) or t <= 0.0 or c0 == c1:
        return c0
    if t >= 1.0:
        return c1
    var a0 = c0.a
    var a1 = c1.a
    var al = min(max(a0 + (a1 - a0) * t, Float32(0.0)), Float32(1.0))
    if al <= 1e-6:
        return Color.TRANSPARENT()
    var lab0 = c0.to_oklab()
    var lab1 = c1.to_oklab()
    var inv_a = 1.0 / al
    var l = (lab0[0] * a0 + (lab1[0] * a1 - lab0[0] * a0) * t) * inv_a
    var ca = (lab0[1] * a0 + (lab1[1] * a1 - lab0[1] * a0) * t) * inv_a
    var cb = (lab0[2] * a0 + (lab1[2] * a1 - lab0[2] * a0) * t) * inv_a
    var lab = SIMD[DType.float32, 4](l, ca, cb, al)
    if _in_srgb_unit(c0) and _in_srgb_unit(c1):
        return Color.from_oklab(lab)
    return Color.from_oklab_unclamped(lab)
