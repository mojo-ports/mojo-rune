# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/gesture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Direct manipulation helpers: velocity tracking, fling projection and rubber-banding.

Deviations: `deceleration::NORMAL/FAST` are the constants `DECELERATION_NORMAL/FAST`;
`VelocityTracker[T]` supports up to 4 lanes like upstream.
"""
from std.math import isfinite, isnan, isinf, inf, copysign
from rune_motion.value import Animatable, Lanes

comptime DECELERATION_NORMAL: Float32 = 0.998
comptime DECELERATION_FAST: Float32 = 0.99


def project(x: Float32, v: Float32, rate: Float32) -> Float32:
    """Where a fling released at `x` with velocity `v` (units/s) comes to rest (UIKit deceleration)."""
    if not isfinite(x):
        return 0.0
    if (not isfinite(v)) or (not isfinite(rate)) or rate <= 0.0 or rate >= 1.0:
        return x
    var projected = x + (v / 1000.0) * rate / (1.0 - rate)
    return projected if isfinite(projected) else x


def rubber_band(overshoot: Float32, dimension: Float32) -> Float32:
    """iOS rubber-band with c = 0.55."""
    return rubber_band_with(overshoot, dimension, 0.55)


def rubber_band_with(overshoot: Float32, dimension: Float32, c: Float32) -> Float32:
    if (not isfinite(dimension)) or dimension <= 0.0 or (not isfinite(c)) or c <= 0.0 or isnan(overshoot):
        return 0.0
    if isinf(overshoot):
        return copysign(dimension, overshoot)
    var x = abs(overshoot)
    var xc = x * c
    var denom = xc / dimension + 1.0
    var y: Float32
    if isfinite(xc) and isfinite(denom):
        y = (1.0 - 1.0 / denom) * dimension
    else:
        var d = Float64(dimension)
        var ratio = (Float64(x) * Float64(c)) / d
        y = Float32((1.0 - 1.0 / (ratio + 1.0)) * d)
    return copysign(y, overshoot)


def rubber_band_clamp(x: Float32, mn: Float32, mx: Float32, dimension: Float32) -> Float32:
    var infty = inf[DType.float32]()
    var lo = mn if isfinite(mn) else -infty
    var hi = mx if isfinite(mx) else infty
    if not (lo <= hi):
        var t = lo
        lo = hi
        hi = t
    if not isfinite(x):
        if x == infty:
            if isfinite(hi):
                return hi
            if isfinite(lo):
                return lo
            return 0.0
        if isfinite(lo):
            return lo
        if isfinite(hi):
            return hi
        return 0.0
    if x < lo:
        return lo + rubber_band(x - lo, dimension)
    if x > hi:
        return hi + rubber_band(x - hi, dimension)
    return x


@fieldwise_init
struct FlingRule(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """Thresholds governing whether a released drag commits or snaps back."""
    var min_distance: Float32
    var velocity_threshold: Float32
    var fraction: Float32

    def __init__(out self):
        self.min_distance = 24.0
        self.velocity_threshold = 500.0
        self.fraction = 0.35

    @staticmethod
    def new(min_distance: Float32, velocity_threshold: Float32, fraction: Float32) -> FlingRule:
        return FlingRule(min_distance, velocity_threshold, fraction)


def fling_commits(travel: Float32, velocity: Float32, span: Float32, rule: FlingRule) -> Bool:
    if (
        (not isfinite(travel)) or (not isfinite(velocity)) or (not isfinite(span))
        or (not isfinite(rule.min_distance)) or (not isfinite(rule.velocity_threshold))
        or (not isfinite(rule.fraction))
    ):
        return False
    var threshold = max(rule.velocity_threshold, Float32(0.0))
    var min_distance = max(rule.min_distance, Float32(0.0))
    if threshold > 0.0 and velocity <= -threshold:
        return False
    var forward_flick = threshold > 0.0 and velocity >= threshold and travel >= min_distance
    var past_fraction = span > 0.0 and travel > span * min(max(rule.fraction, Float32(0.0)), Float32(1.0))
    return forward_flick or past_fraction


comptime SAMPLES = 20
comptime HORIZON: Float64 = 0.100
comptime STOP_GAP: Float64 = 0.040


struct VelocityTracker[T: Animatable](Copyable):
    """Least-squares velocity over the last 100 ms of samples (at most 20)."""
    var t: List[Float64]
    var x: List[SIMD[DType.float32, 4]]
    var len: Int
    var head: Int

    def __init__(out self):
        debug_assert(Self.T.LANES <= 4, "VelocityTracker supports values of up to 4 lanes")
        self.t = List[Float64]()
        self.x = List[SIMD[DType.float32, 4]]()
        for _ in range(SAMPLES):
            self.t.append(0.0)
            self.x.append(SIMD[DType.float32, 4](0))
        self.len = 0
        self.head = 0

    def add(mut self, t: Float64, value: Self.T):
        """Records a position at event time `t`. Non-finite timestamps or values are ignored."""
        if not isfinite(t):
            return
        var l = value.write_lanes()
        for i in range(Self.T.LANES):
            if not isfinite(l[i]):
                return
        self.t[self.head] = t
        self.x[self.head] = SIMD[DType.float32, 4](l[0], l[1], l[2], l[3])
        self.head = (self.head + 1) % SAMPLES
        self.len = min(self.len + 1, SAMPLES)

    def reset(mut self):
        self.len = 0

    def velocity(self) -> Self.T:
        """Velocity in units per second at the newest sample."""
        var out = Lanes(0)
        if self.len >= 2:
            var newest = (self.head + SAMPLES - 1) % SAMPLES
            var t_new = self.t[newest]
            var idx = List[Int]()
            var prev_t = t_new
            for k in range(self.len):
                var i = (newest + SAMPLES - k) % SAMPLES
                var t = self.t[i]
                if prev_t < t or t_new - t > HORIZON or prev_t - t > STOP_GAP:
                    break
                idx.append(i)
                prev_t = t
            var n = len(idx)
            if n >= 2:
                var sum_t = Float64(-0.0)
                for k in range(n):
                    sum_t += self.t[idx[k]] - t_new
                var mean_t = sum_t / Float64(n)
                var vr = Float64(-0.0)
                for k in range(n):
                    var dt = self.t[idx[k]] - t_new - mean_t
                    vr += dt * dt
                if vr > 1e-12:
                    for lane in range(Self.T.LANES):
                        var sx = Float64(-0.0)
                        for k in range(n):
                            sx += Float64(self.x[idx[k]][lane])
                        var mean_x = sx / Float64(n)
                        var cov = Float64(-0.0)
                        for k in range(n):
                            cov += (self.t[idx[k]] - t_new - mean_t) * (Float64(self.x[idx[k]][lane]) - mean_x)
                        var v = Float32(cov / vr)
                        out[lane] = v if isfinite(v) else Float32(0.0)
        return Self.T.read_lanes(out)
