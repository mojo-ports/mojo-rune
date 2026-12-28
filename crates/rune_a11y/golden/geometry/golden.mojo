# Golden driver for the geometry port (step 84.1). Mirrors golden_rust.rs line for line: same generator,
# same call order, same output format. Floats are printed as bit patterns (NaN as `nan`).
# Run by run.sh in this directory.
from std.math import isnan, inf, nan
from rune_a11y.geometry import Affine, Point, Rect, Size, Vec2


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def v(mut self) -> Float64:
        var k = self.n() % 24
        if k == 0:
            return 0.0
        if k == 1:
            var z = Float64(0.0)
            return -z
        if k == 2:
            return nan[DType.float64]()
        if k == 3:
            return inf[DType.float64]()
        if k == 4:
            return -inf[DType.float64]()
        var m = self.n() % 4001
        return (Float64(Int(m)) - 2000.0) / 16.0


def b(x: Float64) -> String:
    if isnan(x):
        return "nan"
    return String(x.to_bits[DType.uint64]())


def pt(p: Point) -> String:
    return b(p.x) + " " + b(p.y)


def vv(v: Vec2) -> String:
    return b(v.x) + " " + b(v.y)


def sz(s: Size) -> String:
    return b(s.width) + " " + b(s.height)


def rc(r: Rect) -> String:
    return b(r.x0) + " " + b(r.y0) + " " + b(r.x1) + " " + b(r.y1)


def af(a: Affine) -> String:
    var c = a.as_coeffs()
    return b(c[0]) + " " + b(c[1]) + " " + b(c[2]) + " " + b(c[3]) + " " + b(c[4]) + " " + b(c[5])


def bo(x: Bool) -> String:
    return "1" if x else "0"


def main():
    var g = G(20260101)
    for _ in range(1500):
        var p = Point(g.v(), g.v())
        var q = Point(g.v(), g.v())
        var v = Vec2(g.v(), g.v())
        var w = Vec2(g.v(), g.v())
        var s = Size(g.v(), g.v())
        var t = Size(g.v(), g.v())
        var k = g.v()
        var k2 = g.v()
        var r = Rect(g.v(), g.v(), g.v(), g.v())
        var r2 = Rect(g.v(), g.v(), g.v(), g.v())
        var a = Affine(g.v(), g.v(), g.v(), g.v(), g.v(), g.v())
        var c = Affine(g.v(), g.v(), g.v(), g.v(), g.v(), g.v())

        print("p_add_v " + pt(p + v))
        print("p_sub_v " + pt(p - v))
        print("p_sub_p " + vv(p.diff(q)))
        print("p_to_vec " + vv(p.to_vec2()))
        print("p_finite " + bo(p.is_finite()))
        var pm = p
        pm += v
        print("p_addassign " + pt(pm))

        print("v_add " + vv(v + w))
        print("v_sub " + vv(v - w))
        print("v_mul " + vv(v * k))
        print("v_rmul " + vv(k * v))
        print("v_div " + vv(v / k))
        print("v_neg " + vv(-v))
        print("v_to_point " + pt(v.to_point()))
        print("v_to_size " + sz(v.to_size()))
        var vm = v
        vm /= k
        print("v_divassign " + vv(vm))

        print("s_mul " + sz(s * k))
        print("s_rmul " + sz(k * s))
        print("s_div " + sz(s / k))
        print("s_add " + sz(s + t))
        print("s_sub " + sz(s - t))
        print("s_to_vec " + vv(s.to_vec2()))
        var sm = s
        sm *= k
        print("s_mulassign " + sz(sm))

        print("r_from_points " + rc(Rect.from_points(p, q)))
        print("r_from_origin_size " + rc(Rect.from_origin_size(p, s)))
        print("r_with_origin " + rc(r.with_origin(p)))
        print("r_with_size " + rc(r.with_size(s)))
        print("r_width " + b(r.width()))
        print("r_height " + b(r.height()))
        print("r_minmax " + b(r.min_x()) + " " + b(r.max_x()) + " " + b(r.min_y()) + " " + b(r.max_y()))
        print("r_origin " + pt(r.origin()))
        print("r_size " + sz(r.size()))
        print("r_abs " + rc(r.abs()))
        print("r_area " + b(r.area()))
        print("r_nan " + bo(r.is_nan()))
        print("r_finite " + bo(r.is_finite()))
        print("r_empty " + bo(r.is_empty()))
        print("r_contains " + bo(r.contains(p)))
        print("r_union " + rc(r.union(r2)))
        print("r_union_pt " + rc(r.union_pt(p)))
        print("r_intersect " + rc(r.intersect(r2)))
        print("r_add " + rc(r + v))
        print("r_sub " + rc(r - v))

        print("a_identity " + af(Affine.identity()))
        print("a_flip_y " + af(Affine.flip_y()))
        print("a_flip_x " + af(Affine.flip_x()))
        print("a_scale " + af(Affine.scale(k)))
        print("a_scale_nu " + af(Affine.scale_non_uniform(k, k2)))
        print("a_translate " + af(Affine.translate(v)))
        print("a_map_unit " + af(Affine.map_unit_square(r)))
        print("a_coeffs " + af(a))
        print("a_det " + b(a.determinant()))
        print("a_inv " + af(a.inverse()))
        print("a_bbox " + rc(a.transform_rect_bbox(r)))
        print("a_finite " + bo(a.is_finite()))
        print("a_nan " + bo(a.is_nan()))
        print("a_mul_p " + pt(a * p))
        print("a_mul_a " + af(a * c))
        print("a_rmul " + af(k * a))
        var am = a
        am *= c
        print("a_mulassign " + af(am))
