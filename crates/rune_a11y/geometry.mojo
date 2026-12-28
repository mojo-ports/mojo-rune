# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/geometry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""2D geometry primitives (`Point`, `Vec2`, `Size`, `Rect`, `Affine`) for accessibility coordinates.

Deviations: `Affine` stores its six coefficients as fields `a..f` (the Rust `[f64; 6]`, same order);
`as_coeffs` returns a tuple. The `IDENTITY`/`FLIP_X`/`FLIP_Y`/`ZERO`/`ORIGIN` constants are static
methods. Tuple `From`/`Add`/`Sub` impls are the `Point(x, y)`/`Vec2` forms. `Into<Vec2>` for `translate`
is `Vec2` only. Debug formatting is not ported. Min/max follow Rust's `f64::min`/`max` (NaN loses,
`-0.0` wins a min tie, `+0.0` wins a max tie).
"""
from std.math import isfinite, isnan, nan


def _nan() -> Float64:
    return nan[DType.float64]()


def _is_neg(x: Float64) -> Bool:
    return (x.to_bits[DType.uint64]() >> 63) == 1


def _fmin(a: Float64, b: Float64) -> Float64:
    if isnan(a):
        return b
    if isnan(b):
        return a
    if a == b:
        return a if _is_neg(a) else b
    return a if a < b else b


def _fmax(a: Float64, b: Float64) -> Float64:
    if isnan(a):
        return b
    if isnan(b):
        return a
    if a == b:
        return b if _is_neg(a) else a
    return a if a > b else b


@fieldwise_init
struct Vec2(Copyable, ImplicitlyCopyable, Movable):
    """A 2D vector."""

    var x: Float64
    var y: Float64

    @staticmethod
    def zero() -> Vec2:
        return Vec2(0.0, 0.0)

    def to_point(self) -> Point:
        return Point(self.x, self.y)

    def to_size(self) -> Size:
        return Size(self.x, self.y)

    def __eq__(self, other: Vec2) -> Bool:
        return self.x == other.x and self.y == other.y

    def __ne__(self, other: Vec2) -> Bool:
        return not (self == other)

    def __add__(self, rhs: Vec2) -> Vec2:
        return Vec2(self.x + rhs.x, self.y + rhs.y)

    def __sub__(self, rhs: Vec2) -> Vec2:
        return Vec2(self.x - rhs.x, self.y - rhs.y)

    def __mul__(self, rhs: Float64) -> Vec2:
        return Vec2(self.x * rhs, self.y * rhs)

    def __rmul__(self, lhs: Float64) -> Vec2:
        return Vec2(lhs * self.x, lhs * self.y)

    def __truediv__(self, rhs: Float64) -> Vec2:
        return self * (1.0 / rhs)

    def __neg__(self) -> Vec2:
        return Vec2(-self.x, -self.y)

    def __iadd__(mut self, rhs: Vec2):
        self = self + rhs

    def __isub__(mut self, rhs: Vec2):
        self = self - rhs

    def __imul__(mut self, rhs: Float64):
        self = self * rhs

    def __itruediv__(mut self, rhs: Float64):
        self = self / rhs


@fieldwise_init
struct Point(Copyable, ImplicitlyCopyable, Movable):
    """A 2D point in physical or local accessibility coordinates."""

    var x: Float64
    var y: Float64

    @staticmethod
    def zero() -> Point:
        return Point(0.0, 0.0)

    def to_vec2(self) -> Vec2:
        return Vec2(self.x, self.y)

    def is_finite(self) -> Bool:
        return isfinite(self.x) and isfinite(self.y)

    def __eq__(self, other: Point) -> Bool:
        return self.x == other.x and self.y == other.y

    def __ne__(self, other: Point) -> Bool:
        return not (self == other)

    def __add__(self, rhs: Vec2) -> Point:
        return Point(self.x + rhs.x, self.y + rhs.y)

    def __sub__(self, rhs: Vec2) -> Point:
        return Point(self.x - rhs.x, self.y - rhs.y)

    def diff(self, other: Point) -> Vec2:
        """Rust `Point - Point`: the vector from `other` to `self`."""
        return Vec2(self.x - other.x, self.y - other.y)

    def __iadd__(mut self, rhs: Vec2):
        self = self + rhs

    def __isub__(mut self, rhs: Vec2):
        self = self - rhs


@fieldwise_init
struct Size(Copyable, ImplicitlyCopyable, Movable):
    """A 2D size."""

    var width: Float64
    var height: Float64

    @staticmethod
    def zero() -> Size:
        return Size(0.0, 0.0)

    def to_vec2(self) -> Vec2:
        return Vec2(self.width, self.height)

    def __eq__(self, other: Size) -> Bool:
        return self.width == other.width and self.height == other.height

    def __ne__(self, other: Size) -> Bool:
        return not (self == other)

    def __mul__(self, rhs: Float64) -> Size:
        return Size(self.width * rhs, self.height * rhs)

    def __rmul__(self, lhs: Float64) -> Size:
        return Size(lhs * self.width, lhs * self.height)

    def __truediv__(self, rhs: Float64) -> Size:
        return Size(self.width / rhs, self.height / rhs)

    def __add__(self, rhs: Size) -> Size:
        return Size(self.width + rhs.width, self.height + rhs.height)

    def __sub__(self, rhs: Size) -> Size:
        return Size(self.width - rhs.width, self.height - rhs.height)

    def __imul__(mut self, rhs: Float64):
        self = self * rhs

    def __itruediv__(mut self, rhs: Float64):
        self = self / rhs

    def __iadd__(mut self, rhs: Size):
        self = self + rhs

    def __isub__(mut self, rhs: Size):
        self = self - rhs


@fieldwise_init
struct Rect(Copyable, ImplicitlyCopyable, Movable):
    """An axis-aligned 2D rectangle."""

    var x0: Float64
    var y0: Float64
    var x1: Float64
    var y1: Float64

    @staticmethod
    def zero() -> Rect:
        return Rect(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def from_points(p0: Point, p1: Point) -> Rect:
        return Rect(p0.x, p0.y, p1.x, p1.y).abs()

    @staticmethod
    def from_origin_size(origin: Point, size: Size) -> Rect:
        return Rect.from_points(origin, origin + size.to_vec2())

    def with_origin(self, origin: Point) -> Rect:
        return Rect.from_origin_size(origin, self.size())

    def with_size(self, size: Size) -> Rect:
        return Rect.from_origin_size(self.origin(), size)

    def width(self) -> Float64:
        return self.x1 - self.x0

    def height(self) -> Float64:
        return self.y1 - self.y0

    def min_x(self) -> Float64:
        return _fmin(self.x0, self.x1)

    def max_x(self) -> Float64:
        return _fmax(self.x0, self.x1)

    def min_y(self) -> Float64:
        return _fmin(self.y0, self.y1)

    def max_y(self) -> Float64:
        return _fmax(self.y0, self.y1)

    def origin(self) -> Point:
        return Point(self.x0, self.y0)

    def size(self) -> Size:
        return Size(self.width(), self.height())

    def abs(self) -> Rect:
        return Rect(
            _fmin(self.x0, self.x1),
            _fmin(self.y0, self.y1),
            _fmax(self.x0, self.x1),
            _fmax(self.y0, self.y1),
        )

    def area(self) -> Float64:
        return self.width() * self.height()

    def is_nan(self) -> Bool:
        return isnan(self.x0) or isnan(self.y0) or isnan(self.x1) or isnan(self.y1)

    def is_finite(self) -> Bool:
        return (
            isfinite(self.x0)
            and isfinite(self.y0)
            and isfinite(self.x1)
            and isfinite(self.y1)
            and isfinite(self.width())
            and isfinite(self.height())
        )

    def is_empty(self) -> Bool:
        return (
            not (self.x1 > self.x0 and self.y1 > self.y0)
            or not isfinite(self.width())
            or not isfinite(self.height())
        )

    def contains(self, point: Point) -> Bool:
        return point.x >= self.x0 and point.x < self.x1 and point.y >= self.y0 and point.y < self.y1

    def union(self, other: Rect) -> Rect:
        return Rect(
            _fmin(self.x0, other.x0),
            _fmin(self.y0, other.y0),
            _fmax(self.x1, other.x1),
            _fmax(self.y1, other.y1),
        )

    def union_pt(self, pt: Point) -> Rect:
        return Rect(
            _fmin(self.x0, pt.x),
            _fmin(self.y0, pt.y),
            _fmax(self.x1, pt.x),
            _fmax(self.y1, pt.y),
        )

    def intersect(self, other: Rect) -> Rect:
        if self.is_nan() or other.is_nan():
            return Rect.zero()
        var x0 = _fmax(self.x0, other.x0)
        var y0 = _fmax(self.y0, other.y0)
        var x1 = _fmin(self.x1, other.x1)
        var y1 = _fmin(self.y1, other.y1)
        return Rect(x0, y0, _fmax(x1, x0), _fmax(y1, y0))

    def __eq__(self, other: Rect) -> Bool:
        return self.x0 == other.x0 and self.y0 == other.y0 and self.x1 == other.x1 and self.y1 == other.y1

    def __ne__(self, other: Rect) -> Bool:
        return not (self == other)

    def __add__(self, v: Vec2) -> Rect:
        return Rect(self.x0 + v.x, self.y0 + v.y, self.x1 + v.x, self.y1 + v.y)

    def __sub__(self, v: Vec2) -> Rect:
        return Rect(self.x0 - v.x, self.y0 - v.y, self.x1 - v.x, self.y1 - v.y)


@fieldwise_init
struct Affine(Copyable, ImplicitlyCopyable, Movable):
    """A 2D affine transform `[a, c, e; b, d, f; 0, 0, 1]` (Rust `[f64; 6]` as `[a, b, c, d, e, f]`)."""

    var a: Float64
    var b: Float64
    var c: Float64
    var d: Float64
    var e: Float64
    var f: Float64

    @staticmethod
    def identity() -> Affine:
        return Affine.scale(1.0)

    @staticmethod
    def flip_y() -> Affine:
        return Affine(1.0, 0.0, 0.0, -1.0, 0.0, 0.0)

    @staticmethod
    def flip_x() -> Affine:
        return Affine(-1.0, 0.0, 0.0, 1.0, 0.0, 0.0)

    @staticmethod
    def scale(s: Float64) -> Affine:
        return Affine(s, 0.0, 0.0, s, 0.0, 0.0)

    @staticmethod
    def scale_non_uniform(s_x: Float64, s_y: Float64) -> Affine:
        return Affine(s_x, 0.0, 0.0, s_y, 0.0, 0.0)

    @staticmethod
    def translate(p: Vec2) -> Affine:
        return Affine(1.0, 0.0, 0.0, 1.0, p.x, p.y)

    @staticmethod
    def map_unit_square(rect: Rect) -> Affine:
        return Affine(rect.width(), 0.0, 0.0, rect.height(), rect.x0, rect.y0)

    def as_coeffs(self) -> Tuple[Float64, Float64, Float64, Float64, Float64, Float64]:
        return (self.a, self.b, self.c, self.d, self.e, self.f)

    def determinant(self) -> Float64:
        return self.a * self.d - self.b * self.c

    def inverse(self) -> Affine:
        var inv_det = 1.0 / self.determinant()
        return Affine(
            inv_det * self.d,
            -inv_det * self.b,
            -inv_det * self.c,
            inv_det * self.a,
            inv_det * (self.c * self.f - self.d * self.e),
            inv_det * (self.b * self.e - self.a * self.f),
        )

    def transform_rect_bbox(self, rect: Rect) -> Rect:
        if self.is_nan() or rect.is_nan():
            return Rect(_nan(), _nan(), _nan(), _nan())
        var p00 = self * Point(rect.x0, rect.y0)
        var p01 = self * Point(rect.x0, rect.y1)
        var p10 = self * Point(rect.x1, rect.y0)
        var p11 = self * Point(rect.x1, rect.y1)
        if (
            isnan(p00.x) or isnan(p00.y) or isnan(p01.x) or isnan(p01.y)
            or isnan(p10.x) or isnan(p10.y) or isnan(p11.x) or isnan(p11.y)
        ):
            return Rect(_nan(), _nan(), _nan(), _nan())
        return Rect.from_points(p00, p01).union(Rect.from_points(p10, p11))

    def is_finite(self) -> Bool:
        return (
            isfinite(self.a) and isfinite(self.b) and isfinite(self.c)
            and isfinite(self.d) and isfinite(self.e) and isfinite(self.f)
        )

    def is_nan(self) -> Bool:
        return (
            isnan(self.a) or isnan(self.b) or isnan(self.c)
            or isnan(self.d) or isnan(self.e) or isnan(self.f)
        )

    def __eq__(self, other: Affine) -> Bool:
        return (
            self.a == other.a and self.b == other.b and self.c == other.c
            and self.d == other.d and self.e == other.e and self.f == other.f
        )

    def __ne__(self, other: Affine) -> Bool:
        return not (self == other)

    def __mul__(self, p: Point) -> Point:
        return Point(
            self.a * p.x + self.c * p.y + self.e,
            self.b * p.x + self.d * p.y + self.f,
        )

    def __mul__(self, o: Affine) -> Affine:
        return Affine(
            self.a * o.a + self.c * o.b,
            self.b * o.a + self.d * o.b,
            self.a * o.c + self.c * o.d,
            self.b * o.c + self.d * o.d,
            self.a * o.e + self.c * o.f + self.e,
            self.b * o.e + self.d * o.f + self.f,
        )

    def __rmul__(self, s: Float64) -> Affine:
        return Affine(s * self.a, s * self.b, s * self.c, s * self.d, s * self.e, s * self.f)

    def __imul__(mut self, o: Affine):
        self = self * o
