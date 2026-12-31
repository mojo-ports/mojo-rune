// Stroker reduce golden (step 69.15): Rust printer for upstream stroker/reduce.rs. The module is
// loaded from the upstream file itself (crate root, so its pub(super) items are reachable here);
// the shim modules below stand in for its `crate::` paths. main.mojo prints the same text; the
// diff must be empty. Inputs come from a shared xorshift64 stream, so both sides see identical bits.
#![allow(dead_code, unused)]

mod geom {
    pub use rune_svg::geom::Point;
}

mod path_stroke {
    pub mod geom {
        pub use rune_svg::path_stroke::bezier::*;
        pub use rune_svg::path_stroke::geom::*;
    }
}

#[path = "../../../../../upstream/src/crates/rune-svg/src/path_stroke/stroker/reduce.rs"]
mod reduce;

use geom::Point;
use path_stroke::geom::{NormalizedF32, NormalizedF32Exclusive};
use reduce::*;

const N: usize = 300;

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn h(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn p(q: Point) -> String {
    format!("{},{}", h(q.x), h(q.y))
}

fn bl(b: bool) -> char {
    if b { '1' } else { '0' }
}

fn rname(k: ReductionType) -> String {
    format!("{:?}", k)
}

fn coord(s: &mut u64) -> f32 {
    ((next(s) % 2001) as f32 - 1000.0) / 16.0
}

fn rpt(s: &mut u64) -> Point {
    let x = coord(s);
    let y = coord(s);
    Point::new(x, y)
}

fn wt(s: &mut u64) -> f32 {
    ((next(s) % 1000 + 1) as f32) / 500.0
}

fn small(s: &mut u64) -> f32 {
    ((next(s) % 1000 + 1) as f32) / 1000.0
}

fn tval(s: &mut u64) -> NormalizedF32 {
    match next(s) % 4 {
        0 => NormalizedF32::ZERO,
        1 => NormalizedF32::ONE,
        _ => NormalizedF32::new_clamped(((next(s) % 1001) as f32) / 1000.0),
    }
}

fn excl(s: &mut u64) -> NormalizedF32Exclusive {
    NormalizedF32Exclusive::new_bounded(((next(s) % 999 + 1) as f32) / 1000.0)
}

// Quad control points: random, or degenerate (repeat or collinear) for the linearity tests.
fn qpts(s: &mut u64) -> [Point; 3] {
    let a = rpt(s);
    let d = Point::new(coord(s) / 8.0, coord(s) / 8.0);
    match next(s) % 5 {
        0 => [a, Point::new(a.x + d.x, a.y + d.y), Point::new(a.x + d.x * 2.0, a.y + d.y * 2.0)],
        1 => [a, a, rpt(s)],
        2 => [a, rpt(s), a],
        3 => [a, rpt(s), rpt(s)],
        _ => [a, Point::new(a.x + d.x, a.y + d.y), rpt(s)],
    }
}

fn cpts(s: &mut u64) -> [Point; 4] {
    let a = rpt(s);
    let d = Point::new(coord(s) / 8.0, coord(s) / 8.0);
    match next(s) % 6 {
        0 => [a, rpt(s), rpt(s), rpt(s)],
        1 => [a, a, rpt(s), rpt(s)],
        2 => {
            let k1 = ((next(s) % 7) as f32) - 3.0;
            let k2 = ((next(s) % 7) as f32) - 3.0;
            let k3 = ((next(s) % 7) as f32) - 3.0;
            [
                a,
                Point::new(a.x + d.x * k1, a.y + d.y * k1),
                Point::new(a.x + d.x * k2, a.y + d.y * k2),
                Point::new(a.x + d.x * k3, a.y + d.y * k3),
            ]
        }
        3 => [a, rpt(s), rpt(s), a],
        4 => [a, rpt(s), a, rpt(s)],
        _ => [a, Point::new(a.x + d.x, a.y + d.y), Point::new(a.x + d.x * 2.0, a.y + d.y * 2.0), rpt(s)],
    }
}

fn qs(q: &QuadConstruct) -> String {
    format!(
        "{} {} {} {} {} {} {} {} {}{}{}",
        p(q.quad[0]),
        p(q.quad[1]),
        p(q.quad[2]),
        p(q.tangent_start),
        p(q.tangent_end),
        h(q.start_t.get()),
        h(q.mid_t.get()),
        h(q.end_t.get()),
        bl(q.start_set),
        bl(q.end_set),
        bl(q.opposite_tangents),
    )
}

fn main() {
    let mut s: u64 = 0x9E37_79B9_7F4A_7C15;
    for _ in 0..N {
        let q = qpts(&mut s);
        let (qp, qk) = check_quad_linear(&q);
        println!("cql {} {}", rname(qk), p(qp));

        let c = qpts(&mut s);
        let w = wt(&mut s);
        let (cp, ck) = check_conic_linear(&c, w);
        println!("ccl {} {}", rname(ck), p(cp));

        let t = tval(&mut s).get();
        println!("ce {} {}", p(conic_eval(&c, w, t)), p(conic_eval_tangent(&c, w, t)));

        let a = rpt(&mut s);
        let b = rpt(&mut s);
        let pt = rpt(&mut s);
        println!("ptl {} {}", h(pt_to_tangent_line(pt, a, b)), h(pt_to_line(pt, a, b)));

        let mut roots = [NormalizedF32Exclusive::new_bounded(0.5); 3];
        let r = intersect_quad_ray(&[a, b], &q, &mut roots);
        let rs: Vec<String> = r.iter().map(|v| h(v.get())).collect();
        println!("irq {} {}", r.len(), rs.join(" "));

        let lim = small(&mut s);
        println!(
            "wd {} sa {} pib {}",
            bl(points_within_dist(a, b, lim)),
            bl(sharp_angle(&q)),
            bl(pt_in_quad_bounds(&q, pt, small(&mut s) / 10.0))
        );

        let cu = cpts(&mut s);
        let mut red = [Point::ZERO; 3];
        let mut tp = Point::ZERO;
        let ck2 = check_cubic_linear(&cu, &mut red, Some(&mut tp));
        println!(
            "ccub {} {} {} {} {}",
            rname(ck2),
            p(tp),
            p(red[0]),
            p(red[1]),
            p(red[2])
        );

        let mut parent = QuadConstruct::default();
        parent.init(tval(&mut s), tval(&mut s));
        parent.quad = q;
        parent.tangent_start = a;
        parent.tangent_end = b;
        let mut c1 = QuadConstruct::default();
        let r1 = c1.init_with_start(&parent);
        let mut c2 = QuadConstruct::default();
        let r2 = c2.init_with_end(&parent);
        println!("qcs {} {} {} {}", bl(r1), qs(&c1), bl(r2), qs(&c2));

        let mut init_only = QuadConstruct::default();
        let ok = init_only.init(tval(&mut s), tval(&mut s));
        println!("qci {} {}", bl(ok), qs(&init_only));
    }
}
