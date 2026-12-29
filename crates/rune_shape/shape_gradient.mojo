# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear and radial colour gradients, 2D rotation helper and `rounded_rect_points`.

Not ported: the `impl Shape` builders (fill_gradient, rotated on Shape, ...) because `Shape`/`Op`
are not part of this port; `Stops` inline/heap/Arc storage is a plain parallel-list pair.
"""
from std.math import atan2, ceil, cos, hypot, isfinite, sin, sqrt
from rune_alloc.alloc_sort import f32_sort_key_bits
from rune_core.color import Color
from rune_shape.stroke_core import sort_order_by_key, fmin32, fmax32
from rune_shape.libm_ffi import sin_cos_f32, hypot_f32

comptime MAX_STOPS = 64
comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]
comptime PI32: Float32 = 3.14159274101257324
comptime TAU32: Float32 = 6.28318548202514648
comptime FRAC_PI_2_32: Float32 = 1.57079637050628662
comptime FRAC_PI_2_64: Float64 = 1.5707963267948966
comptime TOLERANCE: Float32 = 0.1

comptime KIND_LINEAR = 0
comptime KIND_LINEAR_ANGLE = 1
comptime KIND_RADIAL = 2


def _clamp32(x: Float32, lo: Float32, hi: Float32) -> Float32:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def _round64(x: Float64) -> Float64:
    var a = abs(x)
    var f = Float64(Int(a))
    var r = f + 1.0 if a - f >= 0.5 else f
    return -r if x < 0.0 else r


struct Gradient(Copyable):
    var kind: Int
    var start: F2
    var end: F2
    var angle: Float32
    var center: F2
    var radius: F2
    var rotation: Float32
    var positions: List[Float32]
    var colors: List[Color]

    def __init__(out self, kind: Int):
        self.kind = kind
        self.start = F2(0.0, 0.0)
        self.end = F2(0.0, 0.0)
        self.angle = 0.0
        self.center = F2(0.0, 0.0)
        self.radius = F2(0.0, 0.0)
        self.rotation = 0.0
        self.positions = List[Float32]()
        self.colors = List[Color]()

    def is_empty(self) -> Bool:
        return len(self.positions) == 0

    def __eq__(self, o: Gradient) -> Bool:
        if self.kind != o.kind or self.start != o.start or self.end != o.end:
            return False
        if self.angle != o.angle or self.center != o.center or self.radius != o.radius:
            return False
        if self.rotation != o.rotation or len(self.positions) != len(o.positions):
            return False
        for i in range(len(self.positions)):
            if self.positions[i] != o.positions[i] or self.colors[i] != o.colors[i]:
                return False
        return True

    @staticmethod
    def linear(start: F2, end: F2, positions: List[Float32], colors: List[Color]) -> Gradient:
        var g = Gradient(KIND_LINEAR)
        g.start = start
        g.end = end
        if isfinite(start[0]) and isfinite(start[1]) and isfinite(end[0]) and isfinite(end[1]):
            normalize_stops(positions, colors, g.positions, g.colors)
        return g^

    @staticmethod
    def linear_angle(angle: Float32, positions: List[Float32], colors: List[Color]) -> Gradient:
        var g = Gradient(KIND_LINEAR_ANGLE)
        g.angle = angle
        if isfinite(angle):
            normalize_stops(positions, colors, g.positions, g.colors)
        return g^

    @staticmethod
    def vertical(top: Color, bottom: Color) -> Gradient:
        var g = Gradient(KIND_LINEAR_ANGLE)
        g.angle = PI32
        g.positions.append(0.0)
        g.positions.append(1.0)
        g.colors.append(top)
        g.colors.append(bottom)
        return g^

    @staticmethod
    def radial(center: F2, radius: F2, positions: List[Float32], colors: List[Color]) -> Gradient:
        var g = Gradient(KIND_RADIAL)
        g.center = center
        g.radius = radius
        g.rotation = 0.0
        var valid = (
            isfinite(center[0]) and isfinite(center[1]) and isfinite(radius[0]) and isfinite(radius[1])
            and radius[0] > 0.0 and radius[1] > 0.0
        )
        if valid:
            normalize_stops(positions, colors, g.positions, g.colors)
        return g^

    @staticmethod
    def from_kind_and_stops(kind: Gradient, positions: List[Float32], colors: List[Color]) -> Gradient:
        """`kind` supplies only the geometry fields; its stops are replaced."""
        var g = kind.copy()
        g.positions = List[Float32]()
        g.colors = List[Color]()
        normalize_stops(positions, colors, g.positions, g.colors)
        return g^

    def sample(self, t_in: Float32) -> Color:
        var n = len(self.positions)
        if n == 0:
            return Color.TRANSPARENT()
        var t = _clamp32(t_in, 0.0, 1.0) if isfinite(t_in) else Float32(0.0)
        if t <= self.positions[0]:
            return self.colors[0]
        var last_t = self.positions[n - 1]
        var last_c = self.colors[n - 1]
        if t >= last_t:
            return last_c
        for i in range(n - 1):
            var t0 = self.positions[i]
            var t1 = self.positions[i + 1]
            if t <= t1:
                var u = Float32(1.0) if t1 <= t0 + 1e-6 else _clamp32((t - t0) / (t1 - t0), 0.0, 1.0)
                return self.colors[i].mix_premul(self.colors[i + 1], u)
        return last_c

    def heap_bytes(self) -> Int:
        """Owned bytes of the stop buffers (capacity times element size; upstream inline stops are not modelled)."""
        return self.positions.capacity() * 4 + self.colors.capacity() * 16

    def with_alpha(self, alpha: Float32) -> Gradient:
        var a = _clamp32(alpha, 0.0, 1.0) if isfinite(alpha) else Float32(1.0)
        var g = self.copy()
        if a == 1.0:
            return g^
        for i in range(len(g.colors)):
            var c = g.colors[i]
            g.colors[i] = Color(c.r, c.g, c.b, c.a * a)
        return g^

    def rotated(self, radians: Float32, pivot: F2) -> Gradient:
        if not isfinite(radians) or abs(radians) <= 1e-6 or not isfinite(pivot[0]) or not isfinite(pivot[1]):
            return self.copy()
        var s = sin(radians)
        var c = cos(radians)
        var g = self.copy()
        if self.kind == KIND_LINEAR:
            g.start = rotate_point(self.start, pivot, s, c)
            g.end = rotate_point(self.end, pivot, s, c)
        elif self.kind == KIND_LINEAR_ANGLE:
            g.angle = self.angle + radians
        else:
            g.center = rotate_point(self.center, pivot, s, c)
            g.rotation = self.rotation + radians
        return g^

    def _emptied(self) -> Gradient:
        var g = self.copy()
        g.positions = List[Float32]()
        g.colors = List[Color]()
        return g^

    def transformed(self, affine: InlineArrayF6) -> Gradient:
        if self.is_empty():
            return self.copy()
        for i in range(6):
            if not isfinite(affine.v[i]):
                return self.copy()
        var a32 = affine.v[0]
        var b32 = affine.v[1]
        var c32 = affine.v[2]
        var d32 = affine.v[3]
        var tx32 = affine.v[4]
        var ty32 = affine.v[5]
        if (
            abs(a32 - 1.0) <= 1e-6 and abs(b32) <= 1e-6 and abs(c32) <= 1e-6 and abs(d32 - 1.0) <= 1e-6
            and abs(tx32) <= 1e-6 and abs(ty32) <= 1e-6
        ):
            return self.copy()
        var a = Float64(a32)
        var b = Float64(b32)
        var c = Float64(c32)
        var d = Float64(d32)
        var tx = Float64(tx32)
        var ty = Float64(ty32)
        var out = self.copy()
        if self.kind == KIND_LINEAR:
            var s = _xform(self.start, a, b, c, d, tx, ty)
            var e = _xform(self.end, a, b, c, d, tx, ty)
            if not (isfinite(s[0]) and isfinite(s[1]) and isfinite(e[0]) and isfinite(e[1])) or (s[0] == e[0] and s[1] == e[1]):
                return self._emptied()
            out.start = s
            out.end = e
        elif self.kind == KIND_LINEAR_ANGLE:
            var sc = clean_sin_cos(self.angle)
            var dx = sc[0]
            var dy = -sc[1]
            var wx = a * dx + c * dy
            var wy = b * dx + d * dy
            var ln = hypot(wx, wy)
            if not isfinite(ln) or ln <= 1e-12:
                return self._emptied()
            var next_angle = Float32(atan2(wx, -wy))
            if not isfinite(next_angle):
                return self._emptied()
            out.angle = next_angle
        else:
            var ctr = _xform(self.center, a, b, c, d, tx, ty)
            var rx0 = Float64(self.radius[0])
            var ry0 = Float64(self.radius[1])
            var sc = clean_sin_cos(self.rotation)
            var sin_r = sc[0]
            var cos_r = sc[1]
            var u0x = rx0 * cos_r
            var u0y = rx0 * sin_r
            var v0x = -ry0 * sin_r
            var v0y = ry0 * cos_r
            var ux = a * u0x + c * u0y
            var uy = b * u0x + d * u0y
            var vx = a * v0x + c * v0y
            var vy = b * v0x + d * v0y
            var det_j = abs((a * d - b * c) * rx0 * ry0)
            var s_xx = ux * ux + vx * vx
            var s_yy = uy * uy + vy * vy
            var s_xy = ux * uy + vx * vy
            var trace = s_xx + s_yy
            if not (isfinite(det_j) and isfinite(trace) and isfinite(s_xy) and det_j > 0.0):
                return self._emptied()
            var rx: Float32
            var ry: Float32
            var next_rot: Float32
            if abs(s_xy) <= 1e-12 * trace:
                rx = Float32(sqrt(s_xx))
                ry = Float32(sqrt(s_yy))
                next_rot = 0.0
            else:
                var diff = s_xx - s_yy
                var disc = hypot(diff, 2.0 * s_xy)
                var rx_major = sqrt(0.5 * (trace + disc))
                var ry_minor = det_j / rx_major if rx_major > 0.0 else 0.0
                var theta = 0.5 * atan2(2.0 * s_xy, diff)
                rx = Float32(rx_major)
                ry = Float32(ry_minor)
                next_rot = Float32(theta)
            if not (
                isfinite(ctr[0]) and isfinite(ctr[1]) and isfinite(rx) and isfinite(ry) and isfinite(next_rot)
                and rx > 0.0 and ry > 0.0
            ):
                return self._emptied()
            out.center = ctr
            out.radius = F2(rx, ry)
            out.rotation = next_rot
        return out^


@fieldwise_init
struct InlineArrayF6(Copyable, ImplicitlyCopyable):
    """Six f32 affine coefficients `[a, b, c, d, tx, ty]` (stands in for Rust's `[f32; 6]`)."""
    var v: SIMD[DType.float32, 8]

    @staticmethod
    def of(a: Float32, b: Float32, c: Float32, d: Float32, tx: Float32, ty: Float32) -> InlineArrayF6:
        return InlineArrayF6(SIMD[DType.float32, 8](a, b, c, d, tx, ty, 0.0, 0.0))


def _xform(p: F2, a: Float64, b: Float64, c: Float64, d: Float64, tx: Float64, ty: Float64) -> F2:
    var x = Float64(p[0])
    var y = Float64(p[1])
    return F2(Float32(a * x + c * y + tx), Float32(b * x + d * y + ty))


def normalize_stops(
    raw_pos: List[Float32], raw_col: List[Color], mut out_pos: List[Float32], mut out_col: List[Color]
):
    var pos = List[Float32]()
    var col = List[Color]()
    for i in range(len(raw_pos)):
        var t = raw_pos[i]
        if not isfinite(t):
            continue
        pos.append(_clamp32(t, 0.0, 1.0))
        col.append(raw_col[i])
    var n = len(pos)
    if n == 0:
        return
    if n == 1:
        out_pos.append(0.0)
        out_pos.append(1.0)
        out_col.append(col[0])
        out_col.append(col[0])
        return
    if n == 2:
        if f32_sort_key_bits(UInt32(pos[0].to_bits())) > f32_sort_key_bits(UInt32(pos[1].to_bits())):
            out_pos.append(pos[1])
            out_pos.append(pos[0])
            out_col.append(col[1])
            out_col.append(col[0])
        else:
            out_pos.append(pos[0])
            out_pos.append(pos[1])
            out_col.append(col[0])
            out_col.append(col[1])
        return
    var order = List[Int]()
    var keys = List[Int64]()
    for i in range(n):
        order.append(i)
        keys.append(Int64(f32_sort_key_bits(UInt32(pos[i].to_bits()))))
    sort_order_by_key(order, keys)
    var m = min(n, MAX_STOPS)
    for k in range(m):
        out_pos.append(pos[order[k]])
        out_col.append(col[order[k]])


def clean_sin_cos(rad: Float32) -> Tuple[Float64, Float64]:
    """(sin, cos) in f64, snapping exact f32 quarter-turn values to cardinal vectors."""
    var r = Float64(rad)
    var q = _round64(r / FRAC_PI_2_64)
    var exact = False
    if isfinite(q) and abs(q) <= 4.0:
        exact = rad == Float32(q * FRAC_PI_2_64) or rad == Float32(q) * FRAC_PI_2_32
    if exact:
        var qi = Int(q) % 4
        if qi < 0:
            qi += 4
        if qi == 0:
            return (Float64(0.0), Float64(1.0))
        if qi == 1:
            return (Float64(1.0), Float64(0.0))
        if qi == 2:
            return (Float64(0.0), Float64(-1.0))
        return (Float64(-1.0), Float64(0.0))
    return (sin(r), cos(r))


def rotate_point(p: F2, pivot: F2, s: Float32, c: Float32) -> F2:
    var dx = p[0] - pivot[0]
    var dy = p[1] - pivot[1]
    return F2(pivot[0] + c * dx - s * dy, pivot[1] + s * dx + c * dy)


def rounded_rect_points(rect: F4, radii: F4) -> List[F2]:
    var x = rect[0]
    var y = rect[1]
    var w = rect[2]
    var h = rect[3]
    var out = List[F2]()
    if not (w > 0.0 and h > 0.0 and isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h)):
        return out^
    var r = F4(0.0, 0.0, 0.0, 0.0)
    for i in range(4):
        r[i] = fmax32(radii[i], 0.0) if isfinite(radii[i]) else Float32(0.0)
    var f = Float32(1.0)
    if r[0] + r[1] > w:
        f = fmin32(f, w / (r[0] + r[1]))
    if r[2] + r[3] > w:
        f = fmin32(f, w / (r[2] + r[3]))
    if r[0] + r[3] > h:
        f = fmin32(f, h / (r[0] + r[3]))
    if r[1] + r[2] > h:
        f = fmin32(f, h / (r[1] + r[2]))
    for i in range(4):
        r[i] = r[i] * f
    if r[0] == 0.0 and r[1] == 0.0 and r[2] == 0.0 and r[3] == 0.0:
        out.append(F2(x, y))
        out.append(F2(x + w, y))
        out.append(F2(x + w, y + h))
        out.append(F2(x, y + h))
        return out^
    var cx = F4(x + r[0], x + w - r[1], x + w - r[2], x + r[3])
    var cy = F4(y + r[0], y + r[1], y + h - r[2], y + h - r[3])
    var a0 = F4(PI32, Float32(1.5) * PI32, 0.0, FRAC_PI_2_32)
    var a1 = F4(Float32(1.5) * PI32, TAU32, FRAC_PI_2_32, PI32)
    for k in range(4):
        var rad = r[k]
        if rad <= 1e-4:
            out.append(F2(cx[k], cy[k]))
        else:
            var arc_len = rad * FRAC_PI_2_32
            var sf = ceil(sqrt(arc_len / TOLERANCE) * 0.5)
            var steps = Int(_clamp32(sf, 2.0, 64.0))
            for step in range(steps + 1):
                var a = a0[k] + (a1[k] - a0[k]) * (Float32(step) / Float32(steps))
                var sc = sin_cos_f32(a)
                var p = F2(cx[k] + rad * sc[1], cy[k] + rad * sc[0])
                var push = len(out) == 0
                if not push:
                    var prev = out[len(out) - 1]
                    push = hypot_f32(prev[0] - p[0], prev[1] - p[1]) > 1e-4
                if push:
                    out.append(p)
    if len(out) > 2:
        var f0 = out[0]
        var l0 = out[len(out) - 1]
        if hypot_f32(f0[0] - l0[0], f0[1] - l0[1]) <= 1e-4:
            _ = out.pop()
    return out^
