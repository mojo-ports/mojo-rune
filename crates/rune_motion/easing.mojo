# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/easing.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Easing functions: linear, cubic-bezier, steps, piecewise-linear."""
from std.math import floor, isfinite, isnan


enum StepPosition(Copyable, ImplicitlyCopyable):
    case Start
    case End
    case NoJump
    case Both


@fieldwise_init
struct CubicBezier(Copyable, ImplicitlyCopyable):
    var x1: Float32
    var y1: Float32
    var x2: Float32
    var y2: Float32

    @staticmethod
    def make(x1: Float32, y1: Float32, x2: Float32, y2: Float32) -> CubicBezier:
        # x control points are clamped to [0, 1] (NaN -> 0), like CSS.
        var cx1 = Float32(0.0) if (isnan(x1) or x1 < 0.0) else (Float32(1.0) if x1 > 1.0 else x1)
        var cx2 = Float32(0.0) if (isnan(x2) or x2 < 0.0) else (Float32(1.0) if x2 > 1.0 else x2)
        return CubicBezier(cx1, y1, cx2, y2)


def _coeffs(a1: Float32, a2: Float32) -> Tuple[Float32, Float32, Float32]:
    var c = 3.0 * a1
    var b = 3.0 * (a2 - a1) - c
    var a = 1.0 - c - b
    return (a, b, c)


def _sign(x: Float32) -> Float32:
    return -1.0 if x < 0.0 else 1.0


def _clamp01(x: Float32) -> Float32:
    return min(max(x, 0.0), 1.0)


def _bezier_slope_at(b: CubicBezier, t: Float32) -> Float32:
    var cx = _coeffs(b.x1, b.x2)
    var cy = _coeffs(b.y1, b.y2)
    var dx = (3.0 * cx[0] * t + 2.0 * cx[1]) * t + cx[2]
    var dy = (3.0 * cy[0] * t + 2.0 * cy[1]) * t + cy[2]
    if abs(dx) < 1e-6:
        return Float32(0.0) if dy == 0.0 else _sign(dy) * 1e3
    return dy / dx


def _bezier_solve_t(b: CubicBezier, x: Float32) -> Float32:
    var eps = Float32(1e-7)
    var cx = _coeffs(b.x1, b.x2)
    var t = x
    for _ in range(8):
        var err = ((cx[0] * t + cx[1]) * t + cx[2]) * t - x
        if abs(err) < eps:
            return t
        var d = (3.0 * cx[0] * t + 2.0 * cx[1]) * t + cx[2]
        if abs(d) < 1e-6:
            break
        t -= err / d
    var lo = Float32(0.0)
    var hi = Float32(1.0)
    t = x
    for _ in range(40):
        var v = ((cx[0] * t + cx[1]) * t + cx[2]) * t
        if abs(v - x) < eps:
            break
        if x > v:
            lo = t
        else:
            hi = t
        t = (lo + hi) * 0.5
    return t


def bezier_eval_with_slope(b: CubicBezier, x: Float32) -> Tuple[Float32, Float32]:
    if not isfinite(x):
        if isnan(x):
            return (Float32(0.0), Float32(0.0))
        return bezier_eval_with_slope(b, Float32(1.0) if x > 0.0 else Float32(0.0))
    if not (isfinite(b.x1) and isfinite(b.y1) and isfinite(b.x2) and isfinite(b.y2)):
        return (_clamp01(x), Float32(1.0))
    if x <= 0.0:
        var s = _bezier_slope_at(b, 0.0)
        return (Float32(0.0), s if isfinite(s) else Float32(0.0))
    if x >= 1.0:
        var s = _bezier_slope_at(b, 1.0)
        return (Float32(1.0), s if isfinite(s) else Float32(0.0))
    var t = _bezier_solve_t(b, x)
    var cy = _coeffs(b.y1, b.y2)
    var y = ((cy[0] * t + cy[1]) * t + cy[2]) * t
    var s = _bezier_slope_at(b, t)
    if isfinite(y) and isfinite(s):
        return (y, s)
    return (_clamp01(x), Float32(1.0))


def bezier_is_monotonic_unit(b: CubicBezier) -> Bool:
    if not (isfinite(b.x1) and isfinite(b.y1) and isfinite(b.x2) and isfinite(b.y2)):
        return False
    if b.x1 < 0.0 or b.x1 > 1.0 or b.x2 < 0.0 or b.x2 > 1.0:
        return False
    if b.y1 < 0.0 or b.y2 > 1.0:
        return False
    var y1 = b.y1.cast[DType.float64]()
    var y2 = b.y2.cast[DType.float64]()
    var c = 3.0 * y1
    var bb = 3.0 * (y2 - y1) - c
    var a = 1.0 - c - bb
    var qa = 3.0 * a
    var qb = 2.0 * bb
    if qa > 0.0:
        var neg_qb = -qb
        if neg_qb > 0.0 and neg_qb < 2.0 * qa:
            return 4.0 * qa * c >= qb * qb
    return True


def _steps(x: Float32, n: UInt16, pos: StepPosition) -> Float32:
    if isnan(x):
        return 0.0
    if x >= 1.0:
        return 1.0
    var starts = pos == StepPosition.Start or pos == StepPosition.Both
    if x <= 0.0 and not starts:
        return 0.0
    var nf = Float32(max(n, UInt16(1)))
    var step = floor(max(x, 0.0) * nf)
    if starts:
        step += 1.0
    var jumps: Float32
    match pos:
        case StepPosition.Start:
            jumps = nf
        case StepPosition.End:
            jumps = nf
        case StepPosition.Both:
            jumps = nf + 1.0
        case StepPosition.NoJump:
            jumps = max(nf - 1.0, 1.0)
    return _clamp01(min(step, jumps) / jumps)


# Piecewise stops are stored flat as [x0, y0, x1, y1, ...].
def _pw_valid(s: List[Float32]) -> Bool:
    var n = len(s) // 2
    for i in range(n):
        if not (isfinite(s[2 * i]) and isfinite(s[2 * i + 1])):
            return False
        if i > 0 and s[2 * i] < s[2 * i - 2]:
            return False
    return True


def _pw_is_monotonic_unit(s: List[Float32]) -> Bool:
    var n = len(s) // 2
    if n == 0:
        return True
    if n == 1:
        return False
    for i in range(n):
        if not isfinite(s[2 * i]) or s[2 * i + 1] < 0.0 or s[2 * i + 1] > 1.0:
            return False
    if s[0] < 0.0 or s[2 * (n - 1)] > 1.0 or s[1] != 0.0 or s[2 * (n - 1) + 1] != 1.0:
        return False
    for i in range(n - 1):
        var x0 = s[2 * i]
        var y0 = s[2 * i + 1]
        var x1 = s[2 * i + 2]
        var y1 = s[2 * i + 3]
        if not (x1 >= x0 and y1 >= y0 and (x1 > x0 or y1 == y0)):
            return False
    return True


def _piecewise(x: Float32, s: List[Float32]) -> Tuple[Float32, Float32]:
    if not isfinite(x):
        if isnan(x):
            return (Float32(0.0), Float32(0.0))
        return _piecewise(Float32(1.0) if x > 0.0 else Float32(0.0), s)
    var n = len(s) // 2
    if n == 0:
        return (x, Float32(1.0))
    if n == 1:
        if isfinite(s[1]):
            return (s[1], Float32(0.0))
        return (_clamp01(x), Float32(1.0))
    if not _pw_valid(s):
        return (_clamp01(x), Float32(1.0))
    if x < s[0]:
        return (s[1], Float32(0.0))
    if x > s[2 * (n - 1)]:
        return (s[2 * (n - 1) + 1], Float32(0.0))
    # partition_point(|p| p.x <= x), clamped to [1, n-1]
    var i = 0
    while i < n and s[2 * i] <= x:
        i += 1
    i = min(max(i, 1), n - 1)
    var x0 = s[2 * (i - 1)]
    var y0 = s[2 * (i - 1) + 1]
    var x1 = s[2 * i]
    var y1 = s[2 * i + 1]
    var dx = x1.cast[DType.float64]() - x0.cast[DType.float64]()
    if dx <= 0.0:
        return (y1, Float32(0.0))
    var slope64 = (y1.cast[DType.float64]() - y0.cast[DType.float64]()) / dx
    var offset = x.cast[DType.float64]() - x0.cast[DType.float64]()
    var y = y0 if offset == 0.0 else (y0.cast[DType.float64]() + offset * slope64).cast[DType.float32]()
    var slope = slope64.cast[DType.float32]()
    return (y if isfinite(y) else y1, slope if isfinite(slope) else Float32(0.0))


union Easing(Copyable):
    case Linear()
    case Bezier(CubicBezier)
    case Steps(UInt16, StepPosition)
    case Piecewise(List[Float32])

    @staticmethod
    def cubic(x1: Float32, y1: Float32, x2: Float32, y2: Float32) -> Easing:
        return Easing.Bezier(CubicBezier.make(x1, y1, x2, y2))

    # CSS-style presets
    @staticmethod
    def ease() -> Easing:
        return Easing.cubic(0.25, 0.1, 0.25, 1.0)

    @staticmethod
    def ease_in() -> Easing:
        return Easing.cubic(0.42, 0.0, 1.0, 1.0)

    @staticmethod
    def ease_out() -> Easing:
        return Easing.cubic(0.0, 0.0, 0.58, 1.0)

    @staticmethod
    def ease_in_out() -> Easing:
        return Easing.cubic(0.42, 0.0, 0.58, 1.0)

    @staticmethod
    def enter() -> Easing:
        return Easing.cubic(0.2, 0.8, 0.2, 1.0)

    @staticmethod
    def exit() -> Easing:
        return Easing.cubic(0.4, 0.0, 1.0, 1.0)

    @staticmethod
    def overshoot() -> Easing:
        return Easing.cubic(0.34, 1.45, 0.64, 1.0)

    @staticmethod
    def draw_on() -> Easing:
        return Easing.cubic(0.45, 0.0, 0.2, 1.0)

    def eval(self, x: Float32) -> Float32:
        return self.eval_with_slope(x)[0]

    def eval_with_slope(self, x: Float32) -> Tuple[Float32, Float32]:
        if not isfinite(x):
            if isnan(x):
                return (Float32(0.0), Float32(0.0))
            return self.eval_with_slope(Float32(1.0) if x > 0.0 else Float32(0.0))
        match self:
            case Easing.Linear():
                return (x, Float32(1.0))
            case Easing.Bezier(b):
                return bezier_eval_with_slope(b, x)
            case Easing.Steps(n, pos):
                return (_steps(x, n, pos), Float32(0.0))
            case Easing.Piecewise(stops):
                return _piecewise(x, stops)

    def is_linear(self) -> Bool:
        match self:
            case Easing.Linear():
                return True
            case _:
                return False

    def is_monotonic_unit(self) -> Bool:
        match self:
            case Easing.Linear():
                return True
            case Easing.Bezier(b):
                return bezier_is_monotonic_unit(b)
            case Easing.Steps(_, _):
                return False
            case Easing.Piecewise(stops):
                return _pw_is_monotonic_unit(stops)

    def flat_segment_end(self, x: Float64) -> Optional[Float64]:
        """For a `Piecewise` easing, where the flat segment containing progress `x` in `[0, 1)` ends."""
        match self:
            case Easing.Piecewise(stops):
                return _piecewise_flat_end(x, stops)
            case _:
                return Optional[Float64]()


def _piecewise_flat_end(x: Float64, s: List[Float32]) -> Optional[Float64]:
    var none = Optional[Float64]()
    var n = len(s) // 2
    if (not isfinite(x)) or not (x >= 0.0 and x < 1.0) or n == 0:
        return none
    if not _pw_valid(s):
        return none
    if n == 1:
        return Optional[Float64](1.0)
    var xf = Float32(x)
    var first_x = s[0]
    var last_x = s[2 * (n - 1)]
    var clamped = min(max(xf, first_x), last_x)
    var cur_y = _piecewise(xf, s)[0]
    if not isfinite(cur_y):
        return none
    if xf >= last_x:
        if last_x < 1.0:
            return Optional[Float64](1.0)
        return none
    var end_x: Float64
    if xf < first_x:
        end_x = min(Float64(first_x), 1.0)
    else:
        end_x = x
    var i = 0
    while i < n and s[2 * i] <= clamped:
        i += 1
    i = min(max(i, 1), n - 1)
    while i < n:
        var y0 = s[2 * (i - 1) + 1]
        var x1 = s[2 * i]
        var y1 = s[2 * i + 1]
        if y0 != cur_y or y1 != cur_y:
            break
        var next_end = min(Float64(x1), 1.0)
        if next_end > end_x:
            end_x = next_end
        if next_end >= 1.0:
            return Optional[Float64](1.0)
        i += 1
    if i == n and last_x < 1.0 and s[2 * (n - 1) + 1] == cur_y:
        end_x = 1.0
    if end_x > x:
        return Optional[Float64](end_x)
    return none
