# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/geom.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""First-party 2D geometry: points, affine transforms, path commands and raster descriptors."""

from std.math import sin, cos, tan


@fieldwise_init
struct Point(Copyable, ImplicitlyCopyable, Movable):
    var x: Float32
    var y: Float32

    @staticmethod
    def zero() -> Point:
        return Point(0.0, 0.0)

    def dot(self, other: Point) -> Float32:
        return self.x * other.x + self.y * other.y

    def cross(self, other: Point) -> Float32:
        return self.x * other.y - self.y * other.x

    def __add__(self, rhs: Point) -> Point:
        return Point(self.x + rhs.x, self.y + rhs.y)

    def __sub__(self, rhs: Point) -> Point:
        return Point(self.x - rhs.x, self.y - rhs.y)

    def __mul__(self, rhs: Float32) -> Point:
        return Point(self.x * rhs, self.y * rhs)

    def __neg__(self) -> Point:
        return Point(-self.x, -self.y)


comptime Vector = Point


@fieldwise_init
struct Transform(Copyable, ImplicitlyCopyable, Movable):
    """Affine transform in SVG / Skia column layout.

    x' = x * xx + y * yx + x_t, y' = x * xy + y * yy + y_t.
    """

    var xx: Float32
    var xy: Float32
    var yx: Float32
    var yy: Float32
    var x: Float32
    var y: Float32

    @staticmethod
    def identity() -> Transform:
        return Transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)

    @staticmethod
    def translation(x: Float32, y: Float32) -> Transform:
        return Transform(1.0, 0.0, 0.0, 1.0, x, y)

    @staticmethod
    def scale(x: Float32, y: Float32) -> Transform:
        return Transform(x, 0.0, 0.0, y, 0.0, 0.0)

    @staticmethod
    def rotation(angle: Float32) -> Transform:
        var s = sin(angle)
        var c = cos(angle)
        return Transform(c, s, -s, c, 0.0, 0.0)

    @staticmethod
    def skew(x: Float32, y: Float32) -> Transform:
        return Transform(1.0, tan(y), tan(x), 1.0, 0.0, 0.0)

    def transform_point(self, p: Point) -> Point:
        return Point(
            p.x * self.xx + p.y * self.yx + self.x,
            p.x * self.xy + p.y * self.yy + self.y,
        )

    def transform_vector(self, v: Vector) -> Vector:
        return Vector(v.x * self.xx + v.y * self.yx, v.x * self.xy + v.y * self.yy)

    def then_translate(self, x: Float32, y: Float32) -> Transform:
        """Applies self, then translates by (x, y)."""
        return Transform(self.xx, self.xy, self.yx, self.yy, self.x + x, self.y + y)

    def then_scale(self, x: Float32, y: Float32) -> Transform:
        """Applies self, then scales by (x, y)."""
        return self.then(Transform.scale(x, y))

    def then(self, other: Transform) -> Transform:
        """Composes self, then other (p -> other(self(p)))."""
        return Transform(
            self.xx * other.xx + self.xy * other.yx,
            self.xx * other.xy + self.xy * other.yy,
            self.yx * other.xx + self.yy * other.yx,
            self.yx * other.xy + self.yy * other.yy,
            self.x * other.xx + self.y * other.yx + other.x,
            self.x * other.xy + self.y * other.yy + other.y,
        )

    def invert(self) raises -> Optional[Transform]:
        """Inverse affine transform, or None if singular or non-finite."""
        var det = Float64(self.xx) * Float64(self.yy) - Float64(self.xy) * Float64(self.yx)
        if not _finite64(det) or abs(det) < 1e-12:
            return None
        var inv = 1.0 / det
        var xx = Float32(Float64(self.yy) * inv)
        var xy = Float32(-Float64(self.xy) * inv)
        var yx = Float32(-Float64(self.yx) * inv)
        var yy = Float32(Float64(self.xx) * inv)
        var x = Float32((Float64(self.yx) * Float64(self.y) - Float64(self.yy) * Float64(self.x)) * inv)
        var y = Float32((Float64(self.xy) * Float64(self.x) - Float64(self.xx) * Float64(self.y)) * inv)
        if not (_finite32(xx) and _finite32(xy) and _finite32(yx) and _finite32(yy) and _finite32(x) and _finite32(y)):
            return None
        return Transform(xx, xy, yx, yy, x, y)


def _finite32(v: Float32) -> Bool:
    return v == v and abs(v) < Float32(3.4028234663852886e38)


def _finite64(v: Float64) -> Bool:
    return v == v and abs(v) < Float64(1.7976931348623157e308)


# Stroke end-cap geometry.
comptime CAP_BUTT = 0
comptime CAP_SQUARE = 1
comptime CAP_ROUND = 2

# Stroke corner join geometry.
comptime JOIN_BEVEL = 0
comptime JOIN_MITER = 1
comptime JOIN_ROUND = 2

# Polygon fill winding rule.
comptime FILL_NON_ZERO = 0
comptime FILL_EVEN_ODD = 1

# Coordinate system origin for rasterized masks.
comptime ORIGIN_TOP_LEFT = 0
comptime ORIGIN_BOTTOM_LEFT = 1

# Output pixel format of a rasterized mask.
comptime FORMAT_ALPHA = 0
comptime FORMAT_SUBPIXEL = 1


def format_channels(fmt: Int) -> Int:
    if fmt == FORMAT_ALPHA:
        return 1
    return 3


def format_buffer_size(fmt: Int, width: UInt32, height: UInt32) -> Int:
    return Int(width) * Int(height) * format_channels(fmt)


@fieldwise_init
struct Placement(Copyable, ImplicitlyCopyable, Movable):
    """Tight integer bounding box of a rasterized mask relative to the path origin."""

    var left: Int32
    var top: Int32
    var width: UInt32
    var height: UInt32


# Elementary 2D vector path command kinds.
comptime CMD_MOVE_TO = 0
comptime CMD_LINE_TO = 1
comptime CMD_QUAD_TO = 2
comptime CMD_CURVE_TO = 3
comptime CMD_CLOSE = 4


@fieldwise_init
struct Command(Copyable, ImplicitlyCopyable, Movable):
    """Path command: `kind` selects which of the points are meaningful.

    MoveTo/LineTo use p0; QuadTo uses p0 (control) and p1 (end); CurveTo uses p0, p1, p2;
    Close uses none.
    """

    var kind: Int
    var p0: Point
    var p1: Point
    var p2: Point
