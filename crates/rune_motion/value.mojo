# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Values that can animate: anything that maps to a fixed number of independent `f32` lanes.

Deviations: the Rust `[f32; MAX_LANES]` lane buffer is a `SIMD[float32, 16]` (`Lanes`); the trait
methods with default bodies (`add`, `sub`, `scale`, `distance`, `lerp`) are free generic functions;
Rust tuples and arrays are `Pair[A, B]`, `Triple[A, B, C]` and `Arr[T, N]`; `Color::to_oklab` etc.
return `SIMD[float32, 4]` (lane 3 unused) where Rust returns `[f32; 3]`.
"""
from std.math import isfinite, sqrt, copysign
from std.memory import bitcast
from std.ffi import external_call
from rune_motion.math import sin_cos

comptime MAX_LANES = 16
comptime Lanes = SIMD[DType.float32, 16]
comptime V3 = SIMD[DType.float32, 4]


trait Animatable(Copyable, ImplicitlyCopyable, Deinitable):
    """A value made of `LANES` independent scalar lanes (a vector space)."""
    comptime LANES: Int

    def write_lanes(self) -> Lanes:
        ...

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        ...


def lanes[T: Animatable](v: T) -> Lanes:
    return v.write_lanes()


def lane_zip[T: Animatable](a: T, b: T, f: def(Float32, Float32) -> Float32) -> T:
    var x = a.write_lanes()
    var y = b.write_lanes()
    var out = Lanes(0)
    for i in range(T.LANES):
        out[i] = f(x[i], y[i])
    return T.read_lanes(out)


def add[T: Animatable](a: T, b: T) -> T:
    var x = a.write_lanes()
    var y = b.write_lanes()
    var out = Lanes(0)
    for i in range(T.LANES):
        out[i] = x[i] + y[i]
    return T.read_lanes(out)


def sub[T: Animatable](a: T, b: T) -> T:
    var x = a.write_lanes()
    var y = b.write_lanes()
    var out = Lanes(0)
    for i in range(T.LANES):
        out[i] = x[i] - y[i]
    return T.read_lanes(out)


def scale[T: Animatable](a: T, k: Float32) -> T:
    var x = a.write_lanes()
    for i in range(T.LANES):
        x[i] = x[i] * k
    return T.read_lanes(x)


def distance[T: Animatable](a: T, b: T) -> Float32:
    """Euclidean distance in lane space."""
    var x = a.write_lanes()
    var y = b.write_lanes()
    var s = Float32(0.0)
    for i in range(T.LANES):
        s += (x[i] - y[i]) * (x[i] - y[i])
    return sqrt(s)


def lerp[T: Animatable](a: T, b: T, t: Float32) -> T:
    """`a + (b - a) * t` in lane space."""
    var x = a.write_lanes()
    var y = b.write_lanes()
    var out = Lanes(0)
    for i in range(T.LANES):
        out[i] = x[i] + (y[i] - x[i]) * t
    return T.read_lanes(out)


@fieldwise_init
struct F32(Animatable, Defaultable):
    """Rust `f32` as an Animatable."""
    comptime LANES = 1
    var v: Float32

    def __init__(out self):
        self.v = 0.0

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        o[0] = self.v
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return F32(l[0])


@fieldwise_init
struct Vec2(Animatable, Defaultable, Equatable):
    """A 2D point, size or offset in points."""
    comptime LANES = 2
    var x: Float32
    var y: Float32

    def __init__(out self):
        self.x = 0.0
        self.y = 0.0

    @staticmethod
    def ZERO() -> Vec2:
        return Vec2(0.0, 0.0)

    @staticmethod
    def new(x: Float32, y: Float32) -> Vec2:
        return Vec2(x, y)

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        o[0] = self.x
        o[1] = self.y
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Vec2(l[0], l[1])


@fieldwise_init
struct Rect(Animatable, Defaultable, Equatable):
    """An axis-aligned rectangle. It animates as its four **edges** (left, top, right, bottom)."""
    comptime LANES = 4
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32

    def __init__(out self):
        self.x = 0.0
        self.y = 0.0
        self.w = 0.0
        self.h = 0.0

    @staticmethod
    def ZERO() -> Rect:
        return Rect(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def new(x: Float32, y: Float32, w: Float32, h: Float32) -> Rect:
        return Rect(x, y, w, h)

    @staticmethod
    def from_edges(left: Float32, top: Float32, right: Float32, bottom: Float32) -> Rect:
        return Rect(left, top, right - left, bottom - top)

    def right(self) -> Float32:
        return self.x + self.w

    def bottom(self) -> Float32:
        return self.y + self.h

    def edges(self) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](self.x, self.y, self.right(), self.bottom())

    def origin(self) -> Vec2:
        return Vec2(self.x, self.y)

    def size(self) -> Vec2:
        return Vec2(self.w, self.h)

    def center(self) -> Vec2:
        return Vec2(self.x + self.w * 0.5, self.y + self.h * 0.5)

    def translated(self, d: Vec2) -> Rect:
        return Rect(self.x + d.x, self.y + d.y, self.w, self.h)

    def inflate(self, m: Float32) -> Rect:
        return Rect(self.x - m, self.y - m, self.w + 2.0 * m, self.h + 2.0 * m)

    def union(self, o: Rect) -> Rect:
        var x0 = min(self.x, o.x)
        var y0 = min(self.y, o.y)
        var x1 = max(self.x + self.w, o.x + o.w)
        var y1 = max(self.y + self.h, o.y + o.h)
        return Rect(x0, y0, x1 - x0, y1 - y0)

    @staticmethod
    def from_points(a0: Float32, a1: Float32, b0: Float32, b1: Float32) -> Rect:
        return Rect(min(a0, b0), min(a1, b1), abs(a0 - b0), abs(a1 - b1))

    def xywh(self) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](self.x, self.y, self.w, self.h)

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        o[0] = self.x
        o[1] = self.y
        o[2] = self.right()
        o[3] = self.bottom()
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Rect.from_edges(l[0], l[1], l[2], l[3])


@fieldwise_init
struct Corners(Animatable, Defaultable, Equatable):
    """Per-corner radii: top-left, top-right, bottom-right, bottom-left."""
    comptime LANES = 4
    var v: SIMD[DType.float32, 4]

    def __init__(out self):
        self.v = SIMD[DType.float32, 4](0)

    @staticmethod
    def all(r: Float32) -> Corners:
        return Corners(SIMD[DType.float32, 4](r))

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        for i in range(4):
            o[i] = self.v[i]
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Corners(SIMD[DType.float32, 4](l[0], l[1], l[2], l[3]))


@fieldwise_init
struct Sides(Animatable, Defaultable, Equatable):
    """Insets per side (left, top, right, bottom): mask insets and feathers."""
    comptime LANES = 4
    var v: SIMD[DType.float32, 4]

    def __init__(out self):
        self.v = SIMD[DType.float32, 4](0)

    @staticmethod
    def all(x: Float32) -> Sides:
        return Sides(SIMD[DType.float32, 4](x))

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        for i in range(4):
            o[i] = self.v[i]
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Sides(SIMD[DType.float32, 4](l[0], l[1], l[2], l[3]))


@fieldwise_init
struct Blur(Animatable, Defaultable, Equatable):
    """A Gaussian blur sigma (standard deviation) in points."""
    comptime LANES = 1
    var v: Float32

    def __init__(out self):
        self.v = 0.0

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        o[0] = self.v
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Blur(l[0])


@fieldwise_init
struct Transform(Animatable, Defaultable, Equatable):
    """A decomposed 2D transform: translate, then scale and rotate about the node's anchor."""
    comptime LANES = 5
    var translate: Vec2
    var scale: Vec2
    var rotate: Float32  # radians, unwrapped

    def __init__(out self):
        self.translate = Vec2(0.0, 0.0)
        self.scale = Vec2(1.0, 1.0)
        self.rotate = 0.0

    @staticmethod
    def IDENTITY() -> Transform:
        return Transform()

    def to_affine(self, anchor: Vec2) -> SIMD[DType.float32, 8]:
        """`[a, b, c, d, tx, ty]` (column-major like CGAffineTransform), padded to 8."""
        var sc = sin_cos(self.rotate)
        var s = sc[0]
        var c = sc[1]
        var a = c * self.scale.x
        var b = s * self.scale.x
        var cc = -s * self.scale.y
        var d = c * self.scale.y
        var tx = anchor.x + self.translate.x - (a * anchor.x + cc * anchor.y)
        var ty = anchor.y + self.translate.y - (b * anchor.x + d * anchor.y)
        return SIMD[DType.float32, 8](a, b, cc, d, tx, ty, 0.0, 0.0)

    def write_lanes(self) -> Lanes:
        var o = Lanes(0)
        o[0] = self.translate.x
        o[1] = self.translate.y
        o[2] = self.scale.x
        o[3] = self.scale.y
        o[4] = self.rotate
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Transform(Vec2(l[0], l[1]), Vec2(l[2], l[3]), l[4])


comptime PREMUL_ALPHA_EPS: Float32 = 1e-6


def _host_cbrtf(x: Float32) -> Float32:
    return external_call["cbrtf", Float32](x)


def _host_powf(x: Float32, y: Float32) -> Float32:
    return external_call["powf", Float32](x, y)


def srgb_decode(c: Float32) -> Float32:
    if c <= 0.04045:
        return c / 12.92
    return _host_powf((c + 0.055) / 1.055, Float32(2.4))


def srgb_encode(c: Float32) -> Float32:
    if c <= 0.0031308:
        return c * 12.92
    return 1.055 * _host_powf(c, Float32(1.0) / Float32(2.4)) - 0.055


def linear_to_oklab(r: Float32, g: Float32, b: Float32) -> V3:
    """Linear sRGB to OKLab `[L, a, b, 0]` (Ottosson's matrices)."""
    var l = _host_cbrtf(0.41222147 * r + 0.53633255 * g + 0.051445995 * b)
    var m = _host_cbrtf(0.2119035 * r + 0.6806995 * g + 0.10739696 * b)
    var s = _host_cbrtf(0.08830246 * r + 0.28171885 * g + 0.6299787 * b)
    return V3(
        0.21045426 * l + 0.7936178 * m - 0.004072047 * s,
        1.9779985 * l - 2.4285922 * m + 0.4505937 * s,
        0.025904037 * l + 0.78277177 * m - 0.80867577 * s,
        0.0,
    )


def oklab_to_linear_f64(ll: Float32, a: Float32, b: Float32) -> V3:
    var fl = Float64(ll)
    var fa = Float64(a)
    var fb = Float64(b)
    var l = fl + Float64(Float32(0.39633778)) * fa + Float64(Float32(0.21580376)) * fb
    var m = fl - Float64(Float32(0.105561346)) * fa - Float64(Float32(0.06385417)) * fb
    var s = fl - Float64(Float32(0.08948418)) * fa - Float64(Float32(1.2914855)) * fb
    l = l * l * l
    m = m * m * m
    s = s * s * s
    var lo = Float64(-3.4028234663852886e38)
    var hi = Float64(3.4028234663852886e38)
    var r0 = Float64(Float32(4.0767417)) * l - Float64(Float32(3.3077116)) * m + Float64(Float32(0.23096994)) * s
    var r1 = Float64(Float32(-1.268438)) * l + Float64(Float32(2.6097574)) * m - Float64(Float32(0.34131938)) * s
    var r2 = Float64(Float32(-0.0041960863)) * l - Float64(Float32(0.7034186)) * m + Float64(Float32(1.7076147)) * s
    return V3(
        Float32(min(max(r0, lo), hi)), Float32(min(max(r1, lo), hi)), Float32(min(max(r2, lo), hi)), 0.0
    )


def oklab_to_linear(lab: V3) -> V3:
    """OKLab to unclamped linear sRGB with an exact neutral-axis fast path."""
    var ll = lab[0]
    var a = lab[1]
    var b = lab[2]
    if (not isfinite(ll)) or (not isfinite(a)) or (not isfinite(b)):
        return V3(0.0, 0.0, 0.0, 0.0)
    if a == 0.0 and b == 0.0:
        var y = ll * ll * ll
        if y == 0.0:
            y = 0.0
        elif not isfinite(y):
            y = copysign(Float32(3.4028234663852886e38), ll)
        return V3(y, y, y, 0.0)
    var l = ll + 0.39633778 * a + 0.21580376 * b
    var m = ll - 0.105561346 * a - 0.06385417 * b
    var s = ll - 0.08948418 * a - 1.2914855 * b
    l = l * l * l
    m = m * m * m
    s = s * s * s
    var r0 = 4.0767417 * l - 3.3077116 * m + 0.23096994 * s
    var r1 = -1.268438 * l + 2.6097574 * m - 0.34131938 * s
    var r2 = -0.0041960863 * l - 0.7034186 * m + 1.7076147 * s
    if isfinite(r0) and isfinite(r1) and isfinite(r2):
        return V3(r0, r1, r2, 0.0)
    return oklab_to_linear_f64(ll, a, b)


def premul_oklab_lanes(lab: V3, alpha: Float32) -> V3:
    """`[L*a, a*a, b*a, a]`."""
    return V3(lab[0] * alpha, lab[1] * alpha, lab[2] * alpha, alpha)


def unpremul_oklab_lanes(x: V3) -> Optional[Tuple[V3, Float32]]:
    """Straight OKLab (lane 3 unused) and clamped alpha; `None` for transparent or non-finite."""
    var raw_alpha = x[3]
    if (not isfinite(raw_alpha)) or raw_alpha <= PREMUL_ALPHA_EPS:
        return Optional[Tuple[V3, Float32]]()
    var lab = V3(x[0] / raw_alpha, x[1] / raw_alpha, x[2] / raw_alpha, 0.0)
    if (not isfinite(lab[0])) or (not isfinite(lab[1])) or (not isfinite(lab[2])):
        return Optional[Tuple[V3, Float32]]()
    return Optional[Tuple[V3, Float32]]((lab, min(max(raw_alpha, Float32(0.0)), Float32(1.0))))


@fieldwise_init
struct Color(Animatable, Defaultable, Equatable):
    """Encoded sRGB with straight alpha; animates in premultiplied OKLab."""
    comptime LANES = 4
    var r: Float32
    var g: Float32
    var b: Float32
    var a: Float32

    def __init__(out self):
        self.r = 0.0
        self.g = 0.0
        self.b = 0.0
        self.a = 0.0

    @staticmethod
    def TRANSPARENT() -> Color:
        return Color(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def BLACK() -> Color:
        return Color(0.0, 0.0, 0.0, 1.0)

    @staticmethod
    def WHITE() -> Color:
        return Color(1.0, 1.0, 1.0, 1.0)

    @staticmethod
    def rgba(r: Float32, g: Float32, b: Float32, a: Float32) -> Color:
        return Color(r, g, b, a)

    @staticmethod
    def hex(rgb: UInt32) -> Color:
        return Color(
            Float32((rgb >> 16) & 0xFF) / 255.0,
            Float32((rgb >> 8) & 0xFF) / 255.0,
            Float32(rgb & 0xFF) / 255.0,
            1.0,
        )

    def with_alpha(self, a: Float32) -> Color:
        return Color(self.r, self.g, self.b, a)

    def to_oklab(self) -> V3:
        return linear_to_oklab(srgb_decode(self.r), srgb_decode(self.g), srgb_decode(self.b))

    @staticmethod
    def from_oklab(lab: V3, alpha: Float32) -> Color:
        var lin = oklab_to_linear(lab)
        var r = srgb_encode(min(max(lin[0], Float32(0.0)), Float32(1.0)))
        var g = srgb_encode(min(max(lin[1], Float32(0.0)), Float32(1.0)))
        var b = srgb_encode(min(max(lin[2], Float32(0.0)), Float32(1.0)))
        return Color(r, g, b, alpha if isfinite(alpha) else Float32(0.0))

    def write_lanes(self) -> Lanes:
        var p = premul_oklab_lanes(self.to_oklab(), self.a)
        var o = Lanes(0)
        for i in range(4):
            o[i] = p[i]
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        var u = unpremul_oklab_lanes(V3(l[0], l[1], l[2], l[3]))
        if u:
            var t = u.value()
            return Color.from_oklab(t[0], t[1])
        return Color.TRANSPARENT()


struct Pair[A: Animatable, B: Animatable](Animatable, Defaultable, Equatable):
    """Rust tuple `(A, B)`."""
    comptime LANES = Self.A.LANES + Self.B.LANES
    var a: Self.A
    var b: Self.B

    def __init__(out self):
        self.a = Self.A.read_lanes(Lanes(0))
        self.b = Self.B.read_lanes(Lanes(0))

    def __init__(out self, a: Self.A, b: Self.B):
        self.a = a
        self.b = b

    def write_lanes(self) -> Lanes:
        var x = self.a.write_lanes()
        var y = self.b.write_lanes()
        var o = Lanes(0)
        for i in range(Self.A.LANES):
            o[i] = x[i]
        for i in range(Self.B.LANES):
            o[Self.A.LANES + i] = y[i]
        return o

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        var x = Lanes(0)
        var y = Lanes(0)
        for i in range(Self.A.LANES):
            x[i] = l[i]
        for i in range(Self.B.LANES):
            y[i] = l[Self.A.LANES + i]
        return Pair(Self.A.read_lanes(x), Self.B.read_lanes(y))

    def __eq__(self, o: Self) -> Bool:
        var x = self.write_lanes()
        var y = o.write_lanes()
        return x == y


struct Arr[T: Animatable, N: Int](Animatable, Defaultable, Equatable):
    """Rust `[T; N]`: `N` lanes groups of `T.LANES` (at most 16 lanes total)."""
    comptime LANES = Self.T.LANES * Self.N
    var l: Lanes

    def __init__(out self):
        self.l = Lanes(0)

    def __init__(out self, l: Lanes):
        self.l = l

    @staticmethod
    def splat(v: Self.T) -> Self:
        var w = v.write_lanes()
        var o = Lanes(0)
        for i in range(Self.N):
            for j in range(Self.T.LANES):
                o[i * Self.T.LANES + j] = w[j]
        return Arr[Self.T, Self.N](o)

    def get(self, i: Int) -> Self.T:
        var x = Lanes(0)
        for j in range(Self.T.LANES):
            x[j] = self.l[i * Self.T.LANES + j]
        return Self.T.read_lanes(x)

    def write_lanes(self) -> Lanes:
        return self.l

    @staticmethod
    def read_lanes(l: Lanes) -> Self:
        return Arr[Self.T, Self.N](l)

    def __eq__(self, o: Self) -> Bool:
        return self.l == o.l
