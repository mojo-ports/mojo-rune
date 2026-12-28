// Golden printer for the geometry port (step 84.1). Includes the upstream geometry.rs unchanged and
// prints every public operation over generated inputs. Floats are printed as their bit pattern
// (NaN as `nan`), so the output can be compared byte for byte with golden.mojo.
// Built and run by run.sh in this directory.

#[path = "../../../../upstream/src/crates/rune-a11y/src/geometry.rs"]
#[allow(dead_code)]
mod geometry;

use geometry::{Affine, Point, Rect, Size, Vec2};

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }

    fn v(&mut self) -> f64 {
        match self.n() % 24 {
            0 => 0.0,
            1 => -0.0,
            2 => f64::NAN,
            3 => f64::INFINITY,
            4 => f64::NEG_INFINITY,
            _ => ((self.n() % 4001) as f64 - 2000.0) / 16.0,
        }
    }
}

fn b(x: f64) -> String {
    if x.is_nan() { "nan".to_string() } else { x.to_bits().to_string() }
}

fn pt(p: Point) -> String {
    format!("{} {}", b(p.x), b(p.y))
}

fn vv(v: Vec2) -> String {
    format!("{} {}", b(v.x), b(v.y))
}

fn sz(s: Size) -> String {
    format!("{} {}", b(s.width), b(s.height))
}

fn rc(r: Rect) -> String {
    format!("{} {} {} {}", b(r.x0), b(r.y0), b(r.x1), b(r.y1))
}

fn af(a: Affine) -> String {
    let c = a.as_coeffs();
    format!("{} {} {} {} {} {}", b(c[0]), b(c[1]), b(c[2]), b(c[3]), b(c[4]), b(c[5]))
}

fn bo(x: bool) -> String {
    if x { "1".to_string() } else { "0".to_string() }
}

fn main() {
    let mut g = G(20260101);
    for _ in 0..1500 {
        let p = Point::new(g.v(), g.v());
        let q = Point::new(g.v(), g.v());
        let v = Vec2::new(g.v(), g.v());
        let w = Vec2::new(g.v(), g.v());
        let s = Size::new(g.v(), g.v());
        let t = Size::new(g.v(), g.v());
        let k = g.v();
        let k2 = g.v();
        let r = Rect::new(g.v(), g.v(), g.v(), g.v());
        let r2 = Rect::new(g.v(), g.v(), g.v(), g.v());
        let a = Affine::new([g.v(), g.v(), g.v(), g.v(), g.v(), g.v()]);
        let c = Affine::new([g.v(), g.v(), g.v(), g.v(), g.v(), g.v()]);

        println!("p_add_v {}", pt(p + v));
        println!("p_sub_v {}", pt(p - v));
        println!("p_sub_p {}", vv(p - q));
        println!("p_to_vec {}", vv(p.to_vec2()));
        println!("p_finite {}", bo(p.is_finite()));
        let mut pm = p;
        pm += v;
        println!("p_addassign {}", pt(pm));

        println!("v_add {}", vv(v + w));
        println!("v_sub {}", vv(v - w));
        println!("v_mul {}", vv(v * k));
        println!("v_rmul {}", vv(k * v));
        println!("v_div {}", vv(v / k));
        println!("v_neg {}", vv(-v));
        println!("v_to_point {}", pt(v.to_point()));
        println!("v_to_size {}", sz(v.to_size()));
        let mut vm = v;
        vm /= k;
        println!("v_divassign {}", vv(vm));

        println!("s_mul {}", sz(s * k));
        println!("s_rmul {}", sz(k * s));
        println!("s_div {}", sz(s / k));
        println!("s_add {}", sz(s + t));
        println!("s_sub {}", sz(s - t));
        println!("s_to_vec {}", vv(s.to_vec2()));
        let mut sm = s;
        sm *= k;
        println!("s_mulassign {}", sz(sm));

        println!("r_from_points {}", rc(Rect::from_points(p, q)));
        println!("r_from_origin_size {}", rc(Rect::from_origin_size(p, s)));
        println!("r_with_origin {}", rc(r.with_origin(p)));
        println!("r_with_size {}", rc(r.with_size(s)));
        println!("r_width {}", b(r.width()));
        println!("r_height {}", b(r.height()));
        println!("r_minmax {} {} {} {}", b(r.min_x()), b(r.max_x()), b(r.min_y()), b(r.max_y()));
        println!("r_origin {}", pt(r.origin()));
        println!("r_size {}", sz(r.size()));
        println!("r_abs {}", rc(r.abs()));
        println!("r_area {}", b(r.area()));
        println!("r_nan {}", bo(r.is_nan()));
        println!("r_finite {}", bo(r.is_finite()));
        println!("r_empty {}", bo(r.is_empty()));
        println!("r_contains {}", bo(r.contains(p)));
        println!("r_union {}", rc(r.union(r2)));
        println!("r_union_pt {}", rc(r.union_pt(p)));
        println!("r_intersect {}", rc(r.intersect(r2)));
        println!("r_add {}", rc(r + v));
        println!("r_sub {}", rc(r - v));

        println!("a_identity {}", af(Affine::IDENTITY));
        println!("a_flip_y {}", af(Affine::FLIP_Y));
        println!("a_flip_x {}", af(Affine::FLIP_X));
        println!("a_scale {}", af(Affine::scale(k)));
        println!("a_scale_nu {}", af(Affine::scale_non_uniform(k, k2)));
        println!("a_translate {}", af(Affine::translate(v)));
        println!("a_map_unit {}", af(Affine::map_unit_square(r)));
        println!("a_coeffs {}", af(a));
        println!("a_det {}", b(a.determinant()));
        println!("a_inv {}", af(a.inverse()));
        println!("a_bbox {}", rc(a.transform_rect_bbox(r)));
        println!("a_finite {}", bo(a.is_finite()));
        println!("a_nan {}", bo(a.is_nan()));
        println!("a_mul_p {}", pt(a * p));
        println!("a_mul_a {}", af(a * c));
        println!("a_rmul {}", af(k * a));
        let mut am = a;
        am *= c;
        println!("a_mulassign {}", af(am));
    }
}
