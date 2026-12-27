# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""One analytic segment of motion for one scalar lane.

Deviation from upstream (to avoid circular imports): `Layer` is a leaf module, so the spring
constructors take `(omega, zeta)` instead of a `Spring`, and `Layer::start(&Curve, ..)` lives in
curve.mojo as `layer_start`.
"""
from std.math import log, sqrt, isfinite, inf, nan, isnan
from rune_motion.easing import Easing
from rune_motion.math import exp, sin_cos

comptime MAX_SETTLE: Float64 = 120.0
comptime F6 = SIMD[DType.float32, 8]  # 6 used, padded to 8
comptime D6 = SIMD[DType.float64, 8]


@fieldwise_init
struct Eps(Copyable, ImplicitlyCopyable):
    """Settle thresholds: below these the residual offset and speed are invisible."""
    var pos: Float32
    var vel: Float32

    @staticmethod
    def from_pos(pos: Float32) -> Eps:
        """Position-only threshold: velocity is infinite (no speed tail)."""
        return Eps(pos, inf[DType.float32]())


enum Kind(Copyable, ImplicitlyCopyable):
    case Rest
    case Under
    case Critical
    case Over
    case Decay
    case Tween
    case Poly


def proportional_tween(
    duration: Float32, in_flight: Bool, origin: Float32, old_target: Float32, x: Float32, target: Float32
) -> Tuple[Float32, Float32]:
    """`(effective_duration, next_origin)` for a Blend.Proportional tween retarget (CSS reversing)."""
    if (not isfinite(duration)) or duration <= 0.0:
        return (Float32(0.0), target)
    if in_flight:
        var old_span = Float64(old_target) - Float64(origin)
        if old_span != 0.0 and isfinite(old_span):
            var new_delta = Float64(target) - Float64(x)
            var exact_reverse = target == origin
            var opposes = (old_span > 0.0 and new_delta < 0.0) or (old_span < 0.0 and new_delta > 0.0)
            if exact_reverse or opposes:
                var ratio = abs(new_delta) / abs(old_span)
                if isfinite(ratio):
                    if ratio < 1.0:
                        var frac = Float32(max(ratio, 0.0))
                        var scaled = Float32(0.0) if frac == 0.0 else duration * frac
                        return (scaled, old_target)
                    if exact_reverse:
                        return (duration, old_target)
    return (duration, x)


struct Layer(Copyable, Movable):
    var t0: Float64
    var end: Float64
    var c: F6
    var kind: Kind
    var easing: Easing

    def __init__(out self):
        """`Layer::REST`."""
        self.t0 = 0.0
        self.end = -inf[DType.float64]()
        self.c = F6(0)
        self.kind = Kind.Rest
        self.easing = Easing.Linear()

    @staticmethod
    def spring(omega: Float32, zeta: Float32, t0: Float64, offset: Float32, v0: Float32, eps: Eps) -> Layer:
        var layer = Layer.spring_unbounded(omega, zeta, t0, offset, v0)
        match layer.kind:
            case Kind.Rest:
                pass
            case _:
                layer.end = t0 + layer.settle_after(eps)
        return layer^

    @staticmethod
    def spring_unbounded(omega: Float32, zeta: Float32, t0: Float64, offset: Float32, v0: Float32) -> Layer:
        """A spring layer that never ends; for one-off sampling."""
        var out = Layer()
        if (not isfinite(t0)) or (not isfinite(offset)) or (not isfinite(v0)) or (offset == 0.0 and v0 == 0.0):
            return out^
        if (not isfinite(omega)) or omega <= 0.0 or (not isfinite(zeta)) or zeta <= 0.0:
            return out^
        var a = offset
        if abs(zeta - 1.0) < 1e-4:
            var b = v0 + omega * a
            out.kind = Kind.Critical
            out.c = F6(a, b, b - omega * a, -omega * b, omega, 0.0, 0.0, 0.0)
        elif zeta < 1.0:
            var sigma = zeta * omega
            var wd = omega * sqrt(1.0 - zeta * zeta)
            var b = (v0 + sigma * a) / wd
            out.kind = Kind.Under
            out.c = F6(a, b, b * wd - sigma * a, -a * wd - sigma * b, sigma, wd, 0.0, 0.0)
        else:
            var w = Float64(omega)
            var z = Float64(zeta)
            var sm = z + sqrt(z * z - 1.0)
            var r1 = -w / sm
            var r2 = -w * sm
            var inv_diff = 1.0 / (r1 - r2)
            var c1 = (Float64(v0) - r2 * Float64(a)) * inv_diff
            var c2 = (r1 * Float64(a) - Float64(v0)) * inv_diff
            out.kind = Kind.Over
            out.c = F6(Float32(c1), Float32(c2), Float32(r1), Float32(r2), 0.0, 0.0, 0.0, 0.0)
        for i in range(6):
            if not isfinite(out.c[i]):
                return Layer()
        out.t0 = t0
        out.end = inf[DType.float64]()
        return out^

    @staticmethod
    def tween(duration: Float32, easing: Easing, t0: Float64, offset: Float32, velocity: Float32) -> Layer:
        """`velocity` is carried in from before the tween; it fades out by the end."""
        if (
            (not isfinite(t0)) or (not isfinite(duration)) or duration <= 0.0
            or (not isfinite(offset)) or (not isfinite(velocity)) or (offset == 0.0 and velocity == 0.0)
        ):
            return Layer()
        var dur = min(Float64(duration), MAX_SETTLE)
        var dur_f32 = Float32(dur)
        var inv = Float32(1.0) / dur_f32
        if inv <= 0.0 or not isfinite(inv):
            return Layer()
        var out = Layer()
        out.t0 = t0
        out.end = t0 + dur
        out.c = F6(offset, dur_f32, inv, velocity, 0.0, 0.0, 0.0, 0.0)
        out.kind = Kind.Tween
        out.easing = easing.copy()
        return out^

    @staticmethod
    def decay(k: Float32, t0: Float64, v0: Float32, eps: Eps) -> Layer:
        """Exponential decay with rate `k` (1/s); target is the projected rest point."""
        if (not isfinite(t0)) or (not isfinite(k)) or k <= 0.0 or (not isfinite(v0)) or v0 == 0.0:
            return Layer()
        var a = -v0 / k
        if not isfinite(a):
            return Layer()
        var out = Layer()
        out.t0 = t0
        out.c = F6(a, k, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        out.kind = Kind.Decay
        var tau = log(Float64(abs(a)) / Float64(eps.pos))
        if isfinite(eps.vel):
            tau = max(tau, log(Float64(abs(v0)) / Float64(eps.vel)))
        var t = tau / Float64(k)
        out.end = t0 + (MAX_SETTLE if isnan(t) else min(max(t, 0.0), MAX_SETTLE))
        return out^

    @staticmethod
    def hermite(duration: Float32, t0: Float64, offset: Float32, v0: Float32, v1: Float32) -> Layer:
        """Cubic Hermite from `(offset, v0)` to `(0, v1)` over `duration`."""
        if (
            (not isfinite(t0)) or (not isfinite(duration)) or duration <= 0.0
            or (not isfinite(offset)) or (not isfinite(v0)) or (not isfinite(v1))
            or (offset == 0.0 and v0 == 0.0 and v1 == 0.0)
        ):
            return Layer()
        var d = min(Float64(duration), MAX_SETTLE)
        var a = Float64(offset)
        var b = Float64(v0)
        var v1d = Float64(v1)
        var d2 = d * d
        var cc = Float32((-3.0 * a - (2.0 * b + v1d) * d) / d2)
        var dd = Float32((2.0 * a + (v1d + b) * d) / (d2 * d))
        var df = Float32(d)
        if not (isfinite(cc) and isfinite(dd) and isfinite(2.0 * cc) and isfinite(3.0 * dd) and df > 0.0):
            return Layer()
        var out = Layer()
        out.t0 = t0
        out.end = t0 + d
        out.c = F6(offset, v0, cc, dd, df, 0.0, 0.0, 0.0)
        out.kind = Kind.Poly
        return out^

    def sample(self, now: Float64) -> Tuple[Float32, Float32]:
        """`(offset, velocity)` at absolute time `now`."""
        var timed = False
        match self.kind:
            case Kind.Tween | Kind.Poly:
                timed = True
            case _:
                pass
        var rest = False
        match self.kind:
            case Kind.Rest:
                rest = True
            case _:
                pass
        if rest or (now >= self.end and not timed):
            return (Float32(0.0), Float32(0.0))
        var tau = Float32(max(now - self.t0, 0.0))
        ref c = self.c
        match self.kind:
            case Kind.Under:
                var e = exp(-c[4] * tau)
                if e == 0.0:
                    return (Float32(0.0), Float32(0.0))
                var sc = sin_cos(c[5] * tau)
                return (e * (c[0] * sc[1] + c[1] * sc[0]), e * (c[2] * sc[1] + c[3] * sc[0]))
            case Kind.Critical:
                var e = exp(-c[4] * tau)
                if e == 0.0:
                    return (Float32(0.0), Float32(0.0))
                if tau == 0.0:
                    return (c[0], c[2])
                return ((c[0] + c[1] * tau) * e, (c[2] + c[3] * tau) * e)
            case Kind.Over:
                var e1 = exp(c[2] * tau)
                var e2 = exp(c[3] * tau)
                var p1 = Float32(0.0)
                var v1 = Float32(0.0)
                var p2 = Float32(0.0)
                var v2 = Float32(0.0)
                if e1 != 0.0:
                    p1 = c[0] * e1
                    v1 = c[0] * c[2] * e1
                if e2 != 0.0:
                    p2 = c[1] * e2
                    v2 = c[1] * c[3] * e2
                return (p1 + p2, v1 + v2)
            case Kind.Decay:
                var e = exp(-c[1] * tau)
                if e == 0.0:
                    return (Float32(0.0), Float32(0.0))
                return (c[0] * e, -c[1] * c[0] * e)
            case Kind.Tween:
                var tt = min(tau, c[1])
                var u = min(tt * c[2], Float32(1.0))
                var ys = self.easing.eval_with_slope(u)
                var w = 1.0 - u
                var g = tt * w * w
                var dg = w * (1.0 - 3.0 * u)
                return (c[0] * (1.0 - ys[0]) + c[3] * g, -c[0] * ys[1] * c[2] + c[3] * dg)
            case Kind.Poly:
                var tt = min(tau, c[4])
                var a = c[0]
                var b = c[1]
                var cc = c[2]
                var d = c[3]
                return (a + tt * (b + tt * (cc + tt * d)), b + tt * (2.0 * cc + tt * 3.0 * d))
            case Kind.Rest:
                return (Float32(0.0), Float32(0.0))

    def settle_after(self, eps: Eps) -> Float64:
        """Seconds after `t0` until the remaining future offset/velocity are within `eps`."""
        var cc = D6(0)
        for i in range(6):
            cc[i] = Float64(self.c[i])
        var ep = Float64(eps.pos)
        var ev = Float64(eps.vel)
        var check_vel = isfinite(ev)
        var t: Float64
        match self.kind:
            case Kind.Under:
                var tau = log(sqrt(cc[0] * cc[0] + cc[1] * cc[1]) / ep)
                if check_vel:
                    tau = max(tau, log(sqrt(cc[2] * cc[2] + cc[3] * cc[3]) / ev))
                t = tau / cc[4]
            case Kind.Critical:
                var omega = cc[4]
                t = _bisect(False, cc[0], cc[1], cc[2], cc[3], omega, 0.0, ep, ev, check_vel, 1.0 / omega)
            case Kind.Over:
                t = _bisect(True, cc[0], cc[1], cc[0] * cc[2], cc[1] * cc[3], cc[2], cc[3], ep, ev, check_vel, -1.0 / cc[2])
            case _:
                t = 0.0
        if isnan(t):
            return MAX_SETTLE
        return min(max(t, 0.0), MAX_SETTLE)


def _exp64(x: Float64) -> Float64:
    from std.math import exp as e64
    return e64(x)


def _tail_critical(a: Float64, b: Float64, omega: Float64, t: Float64) -> Float64:
    var at_t = abs((a + b * t) * _exp64(-omega * t))
    var ext = Float64(-1.0) if b == 0.0 else 1.0 / omega - a / b
    if ext > t:
        return max(at_t, abs((a + b * ext) * _exp64(-omega * ext)))
    return max(at_t, Float64(0.0))


def _tail_over(a: Float64, b: Float64, r1: Float64, r2: Float64, t: Float64) -> Float64:
    var peak = abs(a * _exp64(r1 * t) + b * _exp64(r2 * t))
    if a != 0.0 and b != 0.0 and r1 < 0.0 and r2 < r1:
        var ratio = -(b * r2) / (a * r1)
        if ratio > 0.0 and isfinite(ratio):
            var ext = log(ratio) / (r1 - r2)
            if ext > t:
                peak = max(peak, abs(a * _exp64(r1 * ext) + b * _exp64(r2 * ext)))
    return peak


def _ok(
    over: Bool, a: Float64, b: Float64, va: Float64, vb: Float64, p: Float64, q: Float64,
    ep: Float64, ev: Float64, check_vel: Bool, t: Float64,
) -> Bool:
    # critical: p = omega.  over: p = r1, q = r2.
    if over:
        return _tail_over(a, b, p, q, t) <= ep and ((not check_vel) or _tail_over(va, vb, p, q, t) <= ev)
    return _tail_critical(a, b, p, t) <= ep and ((not check_vel) or _tail_critical(va, vb, p, t) <= ev)


def _bisect(
    over: Bool, a: Float64, b: Float64, va: Float64, vb: Float64, p: Float64, q: Float64,
    ep: Float64, ev: Float64, check_vel: Bool, scale: Float64,
) -> Float64:
    """Smallest t >= 0 with ok(t), for a predicate that stays true once true."""
    if _ok(over, a, b, va, vb, p, q, ep, ev, check_vel, 0.0):
        return 0.0
    var hi = max(scale, 1e-3)
    while not _ok(over, a, b, va, vb, p, q, ep, ev, check_vel, hi):
        hi *= 2.0
        if hi > MAX_SETTLE:
            return MAX_SETTLE
    var lo = Float64(0.0)
    for _ in range(40):
        var mid = 0.5 * (lo + hi)
        if _ok(over, a, b, va, vb, p, q, ep, ev, check_vel, mid):
            hi = mid
        else:
            lo = mid
    return hi
