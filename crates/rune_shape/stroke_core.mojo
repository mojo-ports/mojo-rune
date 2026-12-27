# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stroke style, shared constants, and numeric helpers for stroke expansion.

The upstream thread-local scratch pools (rest/trim hooks) are performance-only and are not
ported; every call allocates fresh buffers, which does not change any output.
"""
from std.math import isfinite, isnan, isinf, nan, inf
from std.memory import bitcast
from std.hash import Hasher

comptime P2 = SIMD[DType.float64, 2]
comptime F2 = SIMD[DType.float32, 2]

comptime DEFAULT_MITER_LIMIT: Float32 = 4.0
comptime MAX_MITER_LIMIT: Float32 = 1024.0
comptime MAX_STROKE_DASH_ARRAY: Int = 64
comptime MAX_STROKE_DASH_VALUE: Float32 = 1048576.0
comptime MAX_STROKE_DASH_SEGMENTS: Int = 8192
comptime MAX_STROKE_SPAN: Float32 = 262144.0
comptime MAX_STROKE_WIDTH: Float32 = 65536.0
comptime MAX_STROKE_COORD: Float32 = 16777216.0
comptime GEOM_EPS: Float64 = 1e-9
comptime DASH_EPS: Float64 = 1e-12
comptime PI: Float64 = 3.14159265358979323846264338327950288
comptime TAU: Float64 = 6.28318530717958647692528676655900577
comptime SQRT_2: Float64 = 1.41421356237309504880168872420969808
comptime NO_IDX: Int = -1


enum LineCap(Copyable, ImplicitlyCopyable, Equatable):
    case Butt
    case Round
    case Square


enum LineJoin(Copyable, ImplicitlyCopyable, Equatable):
    case Miter
    case Round
    case Bevel


struct Tri(Copyable, ImplicitlyCopyable):
    """One triangle: vertex indices plus the 3-bit antialias edge mask."""
    var a: Int
    var b: Int
    var c: Int
    var mask: UInt32

    def __init__(out self, a: Int, b: Int, c: Int, mask: UInt32):
        self.a = a
        self.b = b
        self.c = c
        self.mask = mask


# ---- Rust-semantics float helpers -------------------------------------------------------


def fmin(a: Float64, b: Float64) -> Float64:
    """Rust f64::min: a NaN operand is ignored."""
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a < b else b


def fmax(a: Float64, b: Float64) -> Float64:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a > b else b


def fmin32(a: Float32, b: Float32) -> Float32:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a < b else b


def fmax32(a: Float32, b: Float32) -> Float32:
    if isnan(a):
        return b
    if isnan(b):
        return a
    return a if a > b else b


def clamp64(x: Float64, lo: Float64, hi: Float64) -> Float64:
    """Rust f64::clamp (NaN passes through)."""
    var v = x
    if v < lo:
        v = lo
    if v > hi:
        v = hi
    return v


def eq2(a: P2, b: P2) -> Bool:
    return a[0] == b[0] and a[1] == b[1]


def eq2f(a: F2, b: F2) -> Bool:
    return a[0] == b[0] and a[1] == b[1]


def finite2(p: P2) -> Bool:
    return isfinite(p[0]) and isfinite(p[1])


def rem_euclid(x: Float64, y: Float64) -> Float64:
    """Rust f64::rem_euclid: fmod then fold a negative remainder up by |y|."""
    var r = _fmod(x, y)
    if r < 0.0:
        return r + abs(y)
    return r


def _fmod(x: Float64, y: Float64) -> Float64:
    if isnan(x) or isnan(y) or not isfinite(x) or y == 0.0:
        return nan[DType.float64]()
    if not isfinite(y):
        return x
    var ax = abs(x)
    var ay = abs(y)
    if ax < ay:
        return x
    # Exact fmod by repeated doubling subtraction (exact in binary floating point).
    var r = ax
    while r >= ay:
        var d = ay
        while d * 2.0 <= r and isfinite(d * 2.0):
            d = d * 2.0
        r = r - d
    if x < 0.0:
        return -r
    return r


def f32_next_up(x: Float32) -> Float32:
    """Rust f32::next_up."""
    if isnan(x) or (isinf(x) and x > 0.0):
        return x
    if x == 0.0:
        return bitcast[DType.float32](UInt32(1))
    var b = bitcast[DType.uint32](x)
    if x > 0.0:
        return bitcast[DType.float32](b + 1)
    return bitcast[DType.float32](b - 1)


def tri_area2_f64(a: F2, b: F2, c: F2) -> Float64:
    return (Float64(b[0]) - Float64(a[0])) * (Float64(c[1]) - Float64(a[1])) - (
        Float64(b[1]) - Float64(a[1])
    ) * (Float64(c[0]) - Float64(a[0]))


def lerp2(a: P2, b: P2, t: Float64) -> P2:
    var k = clamp64(t, 0.0, 1.0)
    return P2(a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k)


def dist2_sq(a: P2, b: P2) -> Float64:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    return dx * dx + dy * dy


# ---- StrokeStyle ----------------------------------------------------------------------


def normalize_dash_array(raw: List[Float32]) -> List[Float32]:
    var out = List[Float32]()
    var n = len(raw)
    if n == 0 or n > MAX_STROKE_DASH_ARRAY:
        return out^
    var even_len = n if n % 2 == 0 else n * 2
    if even_len > MAX_STROKE_DASH_ARRAY:
        return out^
    var vals = List[Float32]()
    var total = Float64(0.0)
    for i in range(n):
        var v = raw[i]
        if not isfinite(v) or v < 0.0:
            return List[Float32]()
        var clamped = fmin32(v, MAX_STROKE_DASH_VALUE)
        vals.append(clamped)
        total += Float64(clamped)
    if not isfinite(total) or total <= 0.0:
        return List[Float32]()
    if n % 2 != 0:
        for i in range(n):
            vals.append(vals[i])
    var all_zero_gaps = True
    var i = 1
    while i < len(vals):
        if vals[i] != 0.0:
            all_zero_gaps = False
        i += 2
    if all_zero_gaps:
        return List[Float32]()
    return vals^


struct StrokeStyle(Copyable):
    var cap: LineCap
    var join: LineJoin
    var miter_limit: Float32
    var dash_array: List[Float32]
    var dash_offset: Float32

    def __init__(out self):
        self.cap = LineCap.Round
        self.join = LineJoin.Round
        self.miter_limit = DEFAULT_MITER_LIMIT
        self.dash_array = List[Float32]()
        self.dash_offset = 0.0

    def with_cap(var self, cap: LineCap) -> StrokeStyle:
        self.cap = cap
        return self^

    def with_join(var self, join: LineJoin) -> StrokeStyle:
        self.join = join
        return self^

    def with_miter_limit(var self, limit: Float32) -> StrokeStyle:
        if isfinite(limit):
            self.miter_limit = min(max(limit, Float32(1.0)), MAX_MITER_LIMIT)
        else:
            self.miter_limit = DEFAULT_MITER_LIMIT
        return self^

    def with_dash_array(var self, dashes: List[Float32]) -> StrokeStyle:
        self.dash_array = normalize_dash_array(dashes)
        return self^

    def with_dash_offset(var self, offset: Float32) -> StrokeStyle:
        if isfinite(offset):
            self.dash_offset = min(max(offset, -MAX_STROKE_DASH_VALUE), MAX_STROKE_DASH_VALUE)
        else:
            self.dash_offset = 0.0
        return self^

    def is_dashed(self) -> Bool:
        return len(self.dash_array) > 0

    def __eq__(self, o: StrokeStyle) -> Bool:
        """Derived PartialEq of the upstream struct: every field, dash entries by value."""
        if self.cap != o.cap or self.join != o.join or self.miter_limit != o.miter_limit:
            return False
        if self.dash_offset != o.dash_offset or len(self.dash_array) != len(o.dash_array):
            return False
        for i in range(len(self.dash_array)):
            if self.dash_array[i] != o.dash_array[i]:
                return False
        return True

    def heap_bytes(self) -> Int:
        """Bytes of the dash-array backing storage (capacity times the element size)."""
        return self.dash_array.capacity() * 4

    def advance_dash_offset(mut self, delta: Float32):
        if len(self.dash_array) == 0 or not isfinite(delta):
            return
        var period = Float64(0.0)
        for i in range(len(self.dash_array)):
            period += Float64(self.dash_array[i])
        if not isfinite(period) or period <= 0.0:
            return
        var nxt = rem_euclid(Float64(self.dash_offset) + Float64(delta), period)
        if isfinite(nxt) and nxt < period:
            self.dash_offset = Float32(nxt)
        else:
            self.dash_offset = 0.0

    def scaled(self, factor: Float32) -> StrokeStyle:
        if len(self.dash_array) == 0 or abs(factor - 1.0) <= Float32(1.1920929e-07):
            return self.copy()
        var out = StrokeStyle()
        out.cap = self.cap
        out.join = self.join
        out.miter_limit = self.miter_limit
        if not isfinite(factor) or factor <= 0.0:
            return out^
        var f = Float64(factor)
        var scaled = List[Float32]()
        var total = Float64(0.0)
        for i in range(len(self.dash_array)):
            var sv = Float32(Float64(self.dash_array[i]) * f)
            if not isfinite(sv) or sv < 0.0:
                return out^
            scaled.append(sv)
            total += Float64(sv)
        var off = Float32(Float64(self.dash_offset) * f)
        if isfinite(total) and total > 0.0 and isfinite(off):
            out.dash_array = scaled^
            out.dash_offset = off
        return out^


def total_key(x: Float64) -> Int64:
    """Order-preserving integer key matching Rust f64::total_cmp."""
    var b = bitcast[DType.int64](x)
    if b < 0:
        return b ^ Int64(0x7FFFFFFFFFFFFFFF)
    return b


def sort_order_by_key(mut order: List[Int], keys: List[Int64]):
    """Stable ascending sort of `order` (indices) by keys[index]. Callers pass unique tie-break
    by index order, matching upstream's `then(a.cmp(&b))`."""
    var n = len(order)
    if n < 2:
        return
    var src = order.copy()
    var dst = List[Int]()
    dst.resize(n, 0)
    var width = 1
    while width < n:
        var i = 0
        while i < n:
            var mid = min(i + width, n)
            var hi = min(i + 2 * width, n)
            var l = i
            var r = mid
            var k = i
            while l < mid and r < hi:
                if keys[src[r]] < keys[src[l]]:
                    dst[k] = src[r]
                    r += 1
                else:
                    dst[k] = src[l]
                    l += 1
                k += 1
            while l < mid:
                dst[k] = src[l]
                l += 1
                k += 1
            while r < hi:
                dst[k] = src[r]
                r += 1
                k += 1
            i += 2 * width
        var tmp = src^
        src = dst^
        dst = tmp^
        width *= 2
    order = src^


enum FillRule(Copyable, ImplicitlyCopyable, Equatable):
    case NonZero
    case EvenOdd


struct Key2(KeyElement, ImplicitlyCopyable):
    """Hashable pair of Ints used as a Dict key (stand-in for upstream FxHashMap tuple keys)."""
    var a: Int
    var b: Int

    def __init__(out self, a: Int, b: Int):
        self.a = a
        self.b = b

    def __eq__(self, o: Self) -> Bool:
        return self.a == o.a and self.b == o.b

    def __hash__[H: Hasher](self, mut hasher: H):
        self.a.__hash__(hasher)
        self.b.__hash__(hasher)


def f64_to_int(x: Float64) -> Int:
    """Rust `as i64`: NaN -> 0, saturating."""
    if isnan(x):
        return 0
    if x >= 9.2e18:
        return 9223372036854775807
    if x <= -9.2e18:
        return -9223372036854775807 - 1
    return Int(x)
