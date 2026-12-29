# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/edge.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Skia's analytic edges (SkAnalyticEdge.cpp, SkAnalyticEdge.h) and its edge builder for an
unclipped path (SkEdgeBuilder.cpp), with the 16.16 fixed point they step in.

Deviations: Rust i32 values are held in Int and every i32 result that Rust could wrap is passed
through `_w` (two's complement truncation to 32 bits, as a release build wraps). Integer
division truncates toward zero as Rust does (`_tdiv`). Rust's EdgeList storage split (inline
stack buffer, owned Vec, borrowed Vec) is not ported: the edges live in a plain List[Edge],
which gives the same results. The `*` and `+` of i32 values are wrapped only where a shift
right, a division, or a comparison reads the result, because wrapping commutes with the rest.
"""

from rune_svg.geom import Point
from rune_svg.path_conic import auto_conic_to_quads
from rune_svg.path_data import (
    PathBuf,
    VERB_CLOSE,
    VERB_CONIC,
    VERB_CUBIC,
    VERB_LINE,
    VERB_MOVE,
    VERB_QUAD,
)
from rune_svg.path_stroke.bezier import (
    chop_cubic_at2,
    chop_quad_at,
    find_unit_quad_roots,
    new_t_values,
    valid_unit_divide,
)
from rune_svg.path_stroke.geom import NormalizedF32Exclusive

comptime FIXED_ONE: Int = 65536
comptime ACCURACY: Int = 2
comptime MAX_COEFF_SHIFT: Int = 6
comptime I32_MAX: Int = 2147483647
comptime I32_MIN: Int = -2147483648
comptime MAX: Int = I32_MAX
comptime MIN: Int = I32_MIN
comptime MASK32: Int = 4294967295
comptime MASK_FRAC16: Int = -65536

comptime KIND_LINE: Int = 0
comptime KIND_QUAD: Int = 1
comptime KIND_CUBIC: Int = 2

comptime COMBINE_NO: Int = 0
comptime COMBINE_PARTIAL: Int = 1
comptime COMBINE_TOTAL: Int = 2


def _w(v: Int) -> Int:
    """Two's complement truncation of v to an i32 value (Rust wrapping arithmetic)."""
    return ((v + 2147483648) & MASK32) - 2147483648


def _sat(v: Int) -> Int:
    """Saturating clamp of v to the i32 range (Rust saturating_add)."""
    if v > I32_MAX:
        return I32_MAX
    if v < I32_MIN:
        return I32_MIN
    return v


def _tdiv(a: Int, b: Int) -> Int:
    """Integer division truncating toward zero (Rust `/`). A zero divisor yields 0."""
    if b == 0:
        return 0
    var q = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        return -q
    return q


def _f32_to_i32(v: Float32) -> Int:
    """Rust `v as i32`: truncates toward zero, saturates, and maps NaN to 0."""
    if v != v:
        return 0
    if v >= 2147483648.0:
        return I32_MAX
    if v <= -2147483648.0:
        return I32_MIN
    return Int(v)


def fdot6_to_fixed(x: Int) -> Int:
    return _w(x << 10)


def fixed_to_fdot6(x: Int) -> Int:
    return x >> 10


def fdot6_round(x: Int) -> Int:
    return _w(x + 32) >> 6


def fixed_mul(a: Int, b: Int) -> Int:
    return _w((a * b) >> 16)


def fixed_div(a: Int, b: Int) -> Int:
    var q = _tdiv(a << 16, b)
    if q > I32_MAX:
        return I32_MAX
    if q < I32_MIN:
        return I32_MIN
    return q


def fdot6_div(a: Int, b: Int) -> Int:
    # Rust: `a as i16 as i32 == a` keeps `(a << 16) / b` inside i32.
    if a >= -32768 and a <= 32767:
        return _tdiv(a << 16, b)
    return fixed_div(a, b)


def ceil_to_int(x: Int) -> Int:
    return (x + 0xFFFF) >> 16


def floor_to_int(x: Int) -> Int:
    return x >> 16


def ceil_to_fixed(x: Int) -> Int:
    return _w(x + 0xFFFF) & MASK_FRAC16


def floor_to_fixed(x: Int) -> Int:
    return x & MASK_FRAC16


def round_to_fixed(x: Int) -> Int:
    return _w(x + 0x8000) & MASK_FRAC16


def sat_add(a: Int, b: Int) -> Int:
    return _sat(a + b)


def to_fdot6(x: Float32, shift: Int) -> Int:
    """A point to FDot6 scaled up `shift` bits, truncated as Skia does (no even rounding)."""
    return _f32_to_i32(x * Float32(1 << (6 + shift)))


def snap_y(y: Int) -> Int:
    var u = (y & MASK32) + (FIXED_ONE >> (ACCURACY + 1))
    return _w(((u & MASK32) >> (16 - ACCURACY)) << (16 - ACCURACY))


def quick_inverse(x: Int) -> Int:
    """Skia's `(1 << 22) / x`, truncated; 0 for x == 0."""
    if x == 0:
        return 0
    return _tdiv(1 << 22, x)


def quick_div(a: Int, b: Int) -> Int:
    var abs_a = abs(a)
    var abs_b = abs(b)
    if abs_b >= 8 and abs_b < 1024 and abs_a < (1 << 12):
        return _w(a * quick_inverse(b)) >> 6
    return fdot6_div(a, b)


def diff_to_shift(dx_in: Int, dy_in: Int, shift_aa: Int) -> Int:
    var dx = abs(dx_in)
    var dy = abs(dy_in)
    var dist: Int
    if dx > dy:
        dist = dx + (dy >> 1)
    else:
        dist = dy + (dx >> 1)
    dist = (dist + (1 << (2 + shift_aa))) >> (3 + shift_aa)
    # Bit length of dist as u32 (32 - leading_zeros), then halved.
    var u = dist & MASK32
    var bits = 0
    while u > 0:
        u = u >> 1
        bits += 1
    return bits >> 1


struct Edge(Copyable, ImplicitlyCopyable, Movable):
    """One analytic edge. Fixed-point fields are i32 values held in Int."""

    var next: Int
    var prev: Int
    var x: Int
    var dx: Int
    var upper_x: Int
    var y: Int
    var upper_y: Int
    var lower_y: Int
    var dy: Int
    var kind: Int
    var curve_count: Int
    var curve_shift: Int
    var winding: Int
    # A quadratic's state (SkAnalyticQuadraticEdge) or a cubic's (SkAnalyticCubicEdge).
    var qx: Int
    var qy: Int
    var qdx: Int
    var qdy: Int
    var qddx: Int
    var qddy: Int
    var qdddx: Int
    var qdddy: Int
    var last_x: Int
    var last_y: Int
    var snapped_x: Int
    var snapped_y: Int
    var to_fixed_shift: Int

    def __init__(out self):
        self.next = 0
        self.prev = 0
        self.x = 0
        self.dx = 0
        self.upper_x = 0
        self.y = 0
        self.upper_y = 0
        self.lower_y = 0
        self.dy = 0
        self.kind = KIND_LINE
        self.curve_count = 0
        self.curve_shift = 0
        self.winding = 1
        self.qx = 0
        self.qy = 0
        self.qdx = 0
        self.qdy = 0
        self.qddx = 0
        self.qddy = 0
        self.qdddx = 0
        self.qdddy = 0
        self.last_x = 0
        self.last_y = 0
        self.snapped_x = 0
        self.snapped_y = 0
        self.to_fixed_shift = 0

    @staticmethod
    def sentinel(at: Int) -> Edge:
        var e = Edge()
        e.x = at
        e.upper_x = at
        e.upper_y = at
        e.lower_y = at
        e.dy = MAX
        return e^

    def set_line(mut self, p0: Point, p1: Point) -> Bool:
        """SkAnalyticEdge::setLine."""
        var x0 = fdot6_to_fixed(to_fdot6(p0.x, ACCURACY)) >> ACCURACY
        var y0 = snap_y(fdot6_to_fixed(to_fdot6(p0.y, ACCURACY)) >> ACCURACY)
        var x1 = fdot6_to_fixed(to_fdot6(p1.x, ACCURACY)) >> ACCURACY
        var y1 = snap_y(fdot6_to_fixed(to_fdot6(p1.y, ACCURACY)) >> ACCURACY)
        var winding = 1
        if y0 > y1:
            var tx = x0
            x0 = x1
            x1 = tx
            var ty = y0
            y0 = y1
            y1 = ty
            winding = -1
        var dy = fixed_to_fdot6(_w(y1 - y0))
        if dy == 0:
            return False
        var dx = fixed_to_fdot6(_w(x1 - x0))
        var slope = quick_div(dx, dy)
        var abs_slope = abs(slope)
        self.x = x0
        self.dx = slope
        self.upper_x = x0
        self.y = y0
        self.upper_y = y0
        self.lower_y = y1
        if dx == 0 or slope == 0:
            self.dy = MAX
        elif abs_slope < 1024:
            self.dy = quick_inverse(abs_slope)
        else:
            self.dy = abs(quick_div(dy, dx))
        self.kind = KIND_LINE
        self.curve_count = 0
        self.winding = winding
        self.curve_shift = 0
        return True

    def update_line(mut self, x0_in: Int, y0_in: Int, x1_in: Int, y1_in: Int, slope: Int) -> Bool:
        """SkAnalyticEdge::updateLine."""
        var x0 = x0_in
        var y0 = y0_in
        var x1 = x1_in
        var y1 = y1_in
        if y0 > y1:
            var tx = x0
            x0 = x1
            x1 = tx
            var ty = y0
            y0 = y1
            y1 = ty
            self.winding = -self.winding
        var dx = fixed_to_fdot6(_w(x1 - x0))
        var dy = fixed_to_fdot6(_w(y1 - y0))
        if dy == 0:
            return False
        var abs_slope = abs(fixed_to_fdot6(slope))
        self.x = x0
        self.dx = slope
        self.upper_x = x0
        self.y = y0
        self.upper_y = y0
        self.lower_y = y1
        if dx == 0 or slope == 0:
            self.dy = MAX
        elif abs_slope < 1024:
            self.dy = quick_inverse(abs_slope)
        else:
            self.dy = abs(quick_div(dy, dx))
        return True

    def set_quad(mut self, pts: List[Point]) -> Bool:
        """SkAnalyticQuadraticEdge::setQuadratic. pts holds the 3 control points."""
        var x0 = to_fdot6(pts[0].x, ACCURACY)
        var y0 = to_fdot6(pts[0].y, ACCURACY)
        var x1 = to_fdot6(pts[1].x, ACCURACY)
        var y1 = to_fdot6(pts[1].y, ACCURACY)
        var x2 = to_fdot6(pts[2].x, ACCURACY)
        var y2 = to_fdot6(pts[2].y, ACCURACY)
        var winding = 1
        if y0 > y2:
            var tx = x0
            x0 = x2
            x2 = tx
            var ty = y0
            y0 = y2
            y2 = ty
            winding = -1
        if fdot6_round(y0) == fdot6_round(y2):
            return False
        var shift = diff_to_shift(
            _w(_w(x1 << 1) - x0 - x2) >> 2, _w(_w(y1 << 1) - y0 - y2) >> 2, ACCURACY
        )
        if shift == 0:
            shift = 1
        elif shift > MAX_COEFF_SHIFT:
            shift = MAX_COEFF_SHIFT
        self.winding = winding
        self.kind = KIND_QUAD
        self.curve_count = 1 << shift
        self.curve_shift = shift - 1
        # div2 is `v << (16 - 6 - 1)`.
        var a = _w((x0 - x1 - x1 + x2) << 9)
        var b = fdot6_to_fixed(x1 - x0)
        self.qx = fdot6_to_fixed(x0)
        self.qdx = _w(b + (a >> shift))
        self.qddx = a >> (shift - 1)
        a = _w((y0 - y1 - y1 + y2) << 9)
        b = fdot6_to_fixed(y1 - y0)
        self.qy = fdot6_to_fixed(y0)
        self.qdy = _w(b + (a >> shift))
        self.qddy = a >> (shift - 1)
        self.last_x = fdot6_to_fixed(x2)
        self.last_y = fdot6_to_fixed(y2)
        self.qx = self.qx >> ACCURACY
        self.qy = self.qy >> ACCURACY
        self.qdx = self.qdx >> ACCURACY
        self.qdy = self.qdy >> ACCURACY
        self.qddx = self.qddx >> ACCURACY
        self.qddy = self.qddy >> ACCURACY
        self.last_x = self.last_x >> ACCURACY
        self.last_y = self.last_y >> ACCURACY
        self.qy = snap_y(self.qy)
        self.last_y = snap_y(self.last_y)
        self.snapped_x = self.qx
        self.snapped_y = self.qy
        return self.update_quad()

    def update_quad(mut self) -> Bool:
        """SkAnalyticQuadraticEdge::updateQuadratic."""
        var success = False
        var count = self.curve_count
        var oldx = self.qx
        var oldy = self.qy
        var dx = self.qdx
        var dy = self.qdy
        var newx: Int
        var newy: Int
        var new_sx: Int
        var new_sy: Int
        var shift = self.curve_shift
        while True:
            var slope: Int
            count -= 1
            if count > 0:
                newx = _w(oldx + (dx >> shift))
                newy = _w(oldy + (dy >> shift))
                if abs(dy >> shift) >= FIXED_ONE * 2 and (abs(dy) << 6) > abs(dx):
                    var diff_y = fixed_to_fdot6(_w(newy - self.snapped_y))
                    if diff_y != 0:
                        slope = quick_div(fixed_to_fdot6(_w(newx - self.snapped_x)), diff_y)
                    else:
                        slope = MAX
                    new_sy = min(self.last_y, round_to_fixed(newy))
                    new_sx = _w(newx - fixed_mul(slope, _w(newy - new_sy)))
                else:
                    new_sy = min(self.last_y, snap_y(newy))
                    new_sx = newx
                    var diff_y = fixed_to_fdot6(_w(new_sy - self.snapped_y))
                    if diff_y != 0:
                        slope = quick_div(fixed_to_fdot6(_w(newx - self.snapped_x)), diff_y)
                    else:
                        slope = MAX
                dx = _w(dx + self.qddx)
                dy = _w(dy + self.qddy)
            else:
                newx = self.last_x
                newy = self.last_y
                new_sy = newy
                new_sx = newx
                var diff_y = fixed_to_fdot6(_w(newy - self.snapped_y))
                if diff_y != 0:
                    slope = quick_div(fixed_to_fdot6(_w(newx - self.snapped_x)), diff_y)
                else:
                    slope = MAX
            if slope < MAX:
                success = self.update_line(self.snapped_x, self.snapped_y, new_sx, new_sy, slope)
            oldx = newx
            oldy = newy
            if not (count > 0 and not success):
                break
        self.qx = newx
        self.qy = newy
        self.qdx = dx
        self.qdy = dy
        self.snapped_x = new_sx
        self.snapped_y = new_sy
        self.curve_count = count
        return success

    def set_cubic(mut self, pts: List[Point]) -> Bool:
        """SkAnalyticCubicEdge::setCubic. pts holds the 4 control points."""
        var x0 = to_fdot6(pts[0].x, ACCURACY)
        var y0 = to_fdot6(pts[0].y, ACCURACY)
        var x1 = to_fdot6(pts[1].x, ACCURACY)
        var y1 = to_fdot6(pts[1].y, ACCURACY)
        var x2 = to_fdot6(pts[2].x, ACCURACY)
        var y2 = to_fdot6(pts[2].y, ACCURACY)
        var x3 = to_fdot6(pts[3].x, ACCURACY)
        var y3 = to_fdot6(pts[3].y, ACCURACY)
        var winding = 1
        if y0 > y3:
            var tx = x0
            x0 = x3
            x3 = tx
            tx = x1
            x1 = x2
            x2 = tx
            var ty = y0
            y0 = y3
            y3 = ty
            ty = y1
            y1 = y2
            y2 = ty
            winding = -1
        if fdot6_round(y0) == fdot6_round(y3):
            return False
        var shift = diff_to_shift(
            _cubic_delta(x0, x1, x2, x3), _cubic_delta(y0, y1, y2, y3), 2
        ) + 1
        if shift > MAX_COEFF_SHIFT:
            shift = MAX_COEFF_SHIFT
        var up = 6
        var down = shift + 6 - 10
        if down < 0:
            down = 0
            up = 10 - shift
        self.winding = winding
        self.kind = KIND_CUBIC
        self.curve_count = -(1 << shift)
        self.curve_shift = shift
        self.to_fixed_shift = down
        var cx = _cubic_coeffs(x0, x1, x2, x3, shift, up)
        var cy = _cubic_coeffs(y0, y1, y2, y3, shift, up)
        self.qx = cx[0]
        self.qdx = cx[1]
        self.qddx = cx[2]
        self.qdddx = cx[3]
        self.last_x = cx[4]
        self.qy = cy[0]
        self.qdy = cy[1]
        self.qddy = cy[2]
        self.qdddy = cy[3]
        self.last_y = cy[4]
        self.qx = self.qx >> ACCURACY
        self.qy = self.qy >> ACCURACY
        self.qdx = self.qdx >> ACCURACY
        self.qdy = self.qdy >> ACCURACY
        self.qddx = self.qddx >> ACCURACY
        self.qddy = self.qddy >> ACCURACY
        self.qdddx = self.qdddx >> ACCURACY
        self.qdddy = self.qdddy >> ACCURACY
        self.last_x = self.last_x >> ACCURACY
        self.last_y = self.last_y >> ACCURACY
        self.qy = snap_y(self.qy)
        self.snapped_y = self.qy
        self.last_y = snap_y(self.last_y)
        return self.update_cubic()

    def update_cubic(mut self) -> Bool:
        """SkAnalyticCubicEdge::updateCubic."""
        var success: Bool
        var count = self.curve_count
        var oldx = self.qx
        var oldy = self.qy
        var newx: Int
        var newy: Int
        var ddshift = self.curve_shift
        var dshift = self.to_fixed_shift
        while True:
            count += 1
            if count < 0:
                newx = _w(oldx + (self.qdx >> dshift))
                self.qdx = _w(self.qdx + (self.qddx >> ddshift))
                self.qddx = _w(self.qddx + self.qdddx)
                newy = _w(oldy + (self.qdy >> dshift))
                self.qdy = _w(self.qdy + (self.qddy >> ddshift))
                self.qddy = _w(self.qddy + self.qdddy)
            else:
                newx = self.last_x
                newy = self.last_y
            if newy < oldy:
                newy = oldy
            var new_sy = snap_y(newy)
            if self.last_y < new_sy:
                new_sy = self.last_y
                count = 0
            var slope: Int
            if fixed_to_fdot6(_w(new_sy - self.snapped_y)) == 0:
                slope = MAX
            else:
                slope = fdot6_div(
                    fixed_to_fdot6(_w(newx - oldx)),
                    fixed_to_fdot6(_w(new_sy - self.snapped_y)),
                )
            success = self.update_line(oldx, self.snapped_y, newx, new_sy, slope)
            oldx = newx
            oldy = newy
            self.snapped_y = new_sy
            if not (count < 0 and not success):
                break
        self.qx = newx
        self.qy = newy
        self.curve_count = count
        return success

    def update(mut self) -> Bool:
        """SkAnalyticEdge::update: true while the edge has more of itself."""
        if self.curve_count < 0:
            return self.update_cubic()
        if self.curve_count > 0:
            return self.update_quad()
        return False

    def keep_continuous(mut self):
        if self.curve_count < 0:
            self.qx = self.x
            self.snapped_y = self.y
        else:
            self.snapped_x = self.x
            self.snapped_y = self.y

    def go_y(mut self, y: Int):
        if y == _w(self.y + FIXED_ONE):
            self.x = sat_add(self.x, self.dx)
            self.y = y
        elif y != self.y:
            var v = self.upper_x + ((self.dx * (y - self.upper_y)) >> 16)
            if v > I32_MAX:
                v = I32_MAX
            elif v < I32_MIN:
                v = I32_MIN
            self.x = v
            self.y = y

    def go_y_shift(mut self, y: Int, shift: Int):
        self.y = y
        self.x = sat_add(self.x, self.dx >> shift)


def _cubic_delta(a: Int, b: Int, c: Int, d: Int) -> Int:
    var one = _w((a * 8 - b * 15 + 6 * c + d) * 19) >> 9
    var two = _w((a + 6 * b - c * 15 + d * 8) * 19) >> 9
    return max(abs(one), abs(two))


def _cubic_coeffs(p0: Int, p1: Int, p2: Int, p3: Int, shift: Int, up: Int) -> List[Int]:
    """The cubic's start, first and second differences, third difference, and end (before >> 2)."""
    var b = _w((3 * (p1 - p0)) << up)
    var c = _w((3 * (p0 - p1 - p1 + p2)) << up)
    var d = _w((p3 + 3 * (p1 - p2) - p0) << up)
    var first = _w(b + (c >> shift) + (d >> (2 * shift)))
    var third = _w((3 * d) >> (shift - 1))
    var second = _w(2 * c + third)
    var out = List[Int]()
    out.append(fdot6_to_fixed(p0))
    out.append(first)
    out.append(second)
    out.append(third)
    out.append(fdot6_to_fixed(p3))
    return out^


def _combine_vertical(edge: Edge, mut last: Edge) -> Int:
    """SkAnalyticEdgeBuilder::combineVertical (the path may cull to the right: it isn't convex).
    Leaves `last` unchanged when it returns COMBINE_NO."""

    if last.kind != KIND_LINE or last.dx != 0 or edge.x != last.x:
        return COMBINE_NO
    if edge.winding == last.winding:
        if edge.lower_y == last.upper_y:
            last.upper_y = edge.upper_y
            last.y = last.upper_y
            return COMBINE_PARTIAL
        if abs(_w(edge.upper_y - last.lower_y)) < 0x100:
            last.lower_y = edge.lower_y
            return COMBINE_PARTIAL
        return COMBINE_NO
    if abs(_w(edge.upper_y - last.upper_y)) < 0x100:
        if abs(_w(edge.lower_y - last.lower_y)) < 0x100:
            return COMBINE_TOTAL
        if edge.lower_y < last.lower_y:
            last.upper_y = edge.lower_y
            last.y = last.upper_y
            return COMBINE_PARTIAL
        last.upper_y = last.lower_y
        last.y = last.upper_y
        last.lower_y = edge.lower_y
        last.winding = edge.winding
        return COMBINE_PARTIAL
    if abs(_w(edge.lower_y - last.lower_y)) < 0x100:
        if edge.upper_y > last.upper_y:
            last.lower_y = edge.upper_y
            return COMBINE_PARTIAL
        last.lower_y = last.upper_y
        last.upper_y = edge.upper_y
        last.y = last.upper_y
        last.winding = edge.winding
        return COMBINE_PARTIAL
    return COMBINE_NO


def chop_quad_at_y_extrema(src: List[Point], mut dst: List[Point]) -> Int:
    """Cuts a quad at its y extremum into `dst` (5 points). Returns 1 when cut, else 0."""
    var a = src[0].y
    var b = src[1].y
    var c = src[2].y
    var ab = a - b
    var bc = b - c
    if ab < 0.0:
        bc = -bc
    if ab == 0.0 or bc < 0.0:
        var t_opt = valid_unit_divide(a - b, a - b - b + c)
        if t_opt:
            var chopped = chop_quad_at(src, t_opt.value())
            for k in range(5):
                dst[k] = chopped[k]
            dst[1] = Point(dst[1].x, dst[2].y)
            dst[3] = Point(dst[3].x, dst[2].y)
            return 1
        if abs(a - b) < abs(b - c):
            b = a
        else:
            b = c
    dst[0] = Point(src[0].x, a)
    dst[1] = Point(src[1].x, b)
    dst[2] = Point(src[2].x, c)
    return 0


def chop_cubic_at_y_extrema(src: List[Point], mut dst: List[Point]) -> Int:
    """Cuts a cubic at its y extrema into `dst` (10 points). Returns the number of cuts."""
    var a = src[0].y
    var b = src[1].y
    var c = src[2].y
    var d = src[3].y
    var ts = find_unit_quad_roots(d - a + 3.0 * (b - c), 2.0 * (a - b - b + c), b - a)
    chop_cubic_at(src, ts, dst)
    var n = len(ts)
    if n > 0:
        dst[2] = Point(dst[2].x, dst[3].y)
        dst[4] = Point(dst[4].x, dst[3].y)
        if n == 2:
            dst[5] = Point(dst[5].x, dst[6].y)
            dst[7] = Point(dst[7].x, dst[6].y)
    return n


def chop_cubic_at(src: List[Point], ts: List[NormalizedF32Exclusive], mut dst: List[Point]):
    """Splits a cubic at each t in ts into dst (3 * len(ts) + 4 points)."""
    if len(ts) == 0:
        for k in range(4):
            dst[k] = src[k]
        return
    var t = ts[0]
    var tmp = List[Point]()
    for k in range(4):
        tmp.append(src[k])
    var off = 0
    for i in range(len(ts)):
        var seg = chop_cubic_at2(tmp, t)
        for k in range(7):
            dst[off + k] = seg[k]
        if i == len(ts) - 1:
            break
        off += 3
        tmp = List[Point]()
        for k in range(4):
            tmp.append(dst[off + k])
        var nt = valid_unit_divide(ts[i + 1].get() - ts[i].get(), 1.0 - ts[i].get())
        if nt:
            t = nt.value()
        else:
            dst[off + 4] = tmp[3]
            dst[off + 5] = tmp[3]
            dst[off + 6] = tmp[3]
            break


def _add_line(mut edges: List[Edge], a: Point, b: Point):
    var e = Edge()
    if not e.set_line(a, b):
        return
    var vertical = e.dx == 0 and e.kind == KIND_LINE
    if vertical and len(edges) > 2:
        var n = len(edges)
        var last = edges[n - 1]
        var combined = _combine_vertical(e, last)
        if combined == COMBINE_TOTAL:
            _ = edges.pop()
        elif combined == COMBINE_PARTIAL:
            edges[n - 1] = last
        else:
            edges.append(e)
    else:
        edges.append(e)


def _add_quad(mut edges: List[Edge], p0: Point, p1: Point, p2: Point):
    var src = List[Point]()
    src.append(p0)
    src.append(p1)
    src.append(p2)
    var mono = List[Point]()
    for _ in range(5):
        mono.append(Point.zero())
    var n = chop_quad_at_y_extrema(src, mono)
    for i in range(n + 1):
        var piece = List[Point]()
        piece.append(mono[i * 2])
        piece.append(mono[i * 2 + 1])
        piece.append(mono[i * 2 + 2])
        var e = Edge()
        if e.set_quad(piece):
            edges.append(e)


def _add_cubic(mut edges: List[Edge], p0: Point, p1: Point, p2: Point, p3: Point):
    var src = List[Point]()
    src.append(p0)
    src.append(p1)
    src.append(p2)
    src.append(p3)
    var mono = List[Point]()
    for _ in range(10):
        mono.append(Point.zero())
    var n = chop_cubic_at_y_extrema(src, mono)
    for i in range(n + 1):
        var piece = List[Point]()
        piece.append(mono[i * 3])
        piece.append(mono[i * 3 + 1])
        piece.append(mono[i * 3 + 2])
        piece.append(mono[i * 3 + 3])
        var e = Edge()
        if e.set_cubic(piece):
            edges.append(e)


def build_edges_into(path: PathBuf, mut edges: List[Edge]):
    """SkEdgeBuilder::build for an unclipped path: lines (consecutive verticals combined),
    quadratics and cubics cut at their y extrema, each contour closed. Two sentinels lead."""
    edges.clear()
    edges.append(Edge.sentinel(MIN))
    edges.append(Edge.sentinel(MAX))
    var pts = path.points.copy()
    var i = 0
    var start = Point.zero()
    var last = Point.zero()
    var is_open = False
    var weight = 0
    for k in range(len(path.verbs)):
        var verb = path.verbs[k]
        if verb == VERB_MOVE:
            if is_open:
                _add_line(edges, last, start)
            start = pts[i]
            last = start
            i += 1
            is_open = False
        elif verb == VERB_LINE:
            _add_line(edges, last, pts[i])
            last = pts[i]
            i += 1
            is_open = True
        elif verb == VERB_QUAD:
            _add_quad(edges, last, pts[i], pts[i + 1])
            last = pts[i + 1]
            i += 2
            is_open = True
        elif verb == VERB_CUBIC:
            _add_cubic(edges, last, pts[i], pts[i + 1], pts[i + 2])
            last = pts[i + 2]
            i += 3
            is_open = True
        elif verb == VERB_CONIC:
            # As SkEdgeBuilder: quads a quarter pixel from the conic, each cut at its y extrema.
            var w = path.weights[weight]
            weight += 1
            var q_opt = auto_conic_to_quads(last, pts[i], pts[i + 1], w, 0.25)
            if q_opt:
                var q = q_opt.value().copy()
                for kq in range(q.len):
                    _add_quad(edges, q.points[2 * kq], q.points[2 * kq + 1], q.points[2 * kq + 2])
            last = pts[i + 1]
            i += 2
            is_open = True
        elif verb == VERB_CLOSE:
            if is_open:
                _add_line(edges, last, start)
            last = start
            is_open = False
    if is_open:
        _add_line(edges, last, start)
