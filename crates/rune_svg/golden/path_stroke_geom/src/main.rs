// Path stroke geom golden (step 69.5): Rust printer for the public path_stroke geom, bezier and
// conic surface. main.mojo prints the same text; the diff must be empty. Inputs come from a shared
// xorshift64 stream and integer-derived f32 values, so both sides see identical bits.
use rune_svg::geom::{Point, Transform};
use rune_svg::path_stroke::bezier::{
    chop_cubic_at2, chop_quad_at, eval_cubic_pos_at, eval_cubic_tangent_at, eval_quad_at,
    eval_quad_tangent_at, find_cubic_cusp, find_cubic_inflections, find_cubic_max_curvature,
    find_quad_max_curvature, find_unit_quad_roots, valid_unit_divide,
};
use rune_svg::path_stroke::conic::{AutoConicToQuads, Conic};
use rune_svg::path_stroke::geom::{
    NormalizedF32, NormalizedF32Exclusive, PathDirection, bound, compute_resolution_scale,
    interp_pt, is_nearly_zero, is_nearly_zero_within, pt_almost_equal, pt_distance,
    pt_distance_sqd, pt_equals_within_tolerance, pt_is_zero, pt_length, pt_length_sqd,
    pt_rotate_ccw, pt_rotate_cw, pt_set_length, pt_set_normalize, transform_map_points,
};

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

fn on_n(o: Option<NormalizedF32>) -> String {
    o.map_or("none".to_string(), |v| h(v.get()))
}

fn on_e(o: Option<NormalizedF32Exclusive>) -> String {
    o.map_or("none".to_string(), |v| h(v.get()))
}

fn coord(s: &mut u64) -> f32 {
    ((next(s) % 2001) as f32 - 1000.0) / 16.0
}

fn zc(s: &mut u64) -> f32 {
    if next(s) % 5 == 0 { 0.0 } else { coord(s) }
}

fn rpt(s: &mut u64) -> Point {
    let x = coord(s);
    let y = coord(s);
    Point::new(x, y)
}

fn rtr(s: &mut u64) -> Transform {
    let mut v = [0f32; 6];
    for e in v.iter_mut() {
        *e = if next(s) % 5 == 0 { 0.0 } else { coord(s) / 8.0 };
    }
    Transform::new(v[0], v[1], v[2], v[3], v[4], v[5])
}

fn ncoord(s: &mut u64) -> f32 {
    ((next(s) % 1200) as f32 - 100.0) / 1000.0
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

fn main() {
    let mut s: u64 = 0x9E37_79B9_7F4A_7C15;
    for _ in 0..N {
        // Scalar helpers and normalized wrappers.
        let v = ncoord(&mut s);
        let t = (next(&mut s) % 100) as f32 / 100000.0;
        println!(
            "nn {} {}",
            on_n(NormalizedF32::new(v)),
            h(NormalizedF32::new_clamped(v).get())
        );
        println!("bound {}", h(bound(v, -0.5, 0.5)));
        println!(
            "nearly {}{}",
            bl(is_nearly_zero(v)),
            bl(is_nearly_zero_within(v, t))
        );

        // Point helpers.
        let k = next(&mut s) % 7;
        let a = rpt(&mut s);
        let mut b = rpt(&mut s);
        if k == 0 {
            b = a;
        }
        println!(
            "pl {} {} {} {}",
            h(pt_length(a)),
            h(pt_length_sqd(a)),
            h(pt_distance(a, b)),
            h(pt_distance_sqd(a, b))
        );
        println!(
            "pz {}{}{}",
            bl(pt_is_zero(a)),
            bl(pt_equals_within_tolerance(a, b, t)),
            bl(pt_almost_equal(a, b))
        );
        println!(
            "rot {} {} {}",
            p(pt_rotate_cw(a)),
            p(pt_rotate_ccw(a)),
            p(interp_pt(a, b, v))
        );
        let mut q = Point::new(0.0, 0.0);
        let ok = pt_set_normalize(&mut q, a.x, a.y);
        println!("norm {} {}", bl(ok), p(q));
        let mut q2 = a;
        let ok2 = pt_set_length(&mut q2, v * 10.0);
        println!("setlen {} {}", bl(ok2), p(q2));

        // Transforms.
        let tr = rtr(&mut s);
        println!("res {}", h(compute_resolution_scale(&tr)));
        let c = rpt(&mut s);
        let mut pts = vec![a, b, c];
        transform_map_points(tr, &mut pts);
        println!("map {} {} {}", p(pts[0]), p(pts[1]), p(pts[2]));

        // Bezier: unit divide, chops, roots, curvature, eval, inflection and cusp.
        let x = coord(&mut s);
        let y = coord(&mut s);
        println!("vud {}", on_e(valid_unit_divide(x, y)));

        let k = next(&mut s) % 6;
        let qa = rpt(&mut s);
        let mut qb = rpt(&mut s);
        let qc = rpt(&mut s);
        if k == 0 {
            qb = qa;
        }
        let src3 = [qa, qb, qc];
        let te = excl(&mut s);
        let mut d5 = [Point::new(0.0, 0.0); 5];
        chop_quad_at(&src3, te, &mut d5);
        println!(
            "chopq {}",
            d5.iter().map(|q| p(*q)).collect::<Vec<_>>().join(" ")
        );

        let mut src4 = [qa, qb, qc, rpt(&mut s)];
        if k == 1 {
            src4[1] = src4[0];
        }
        if k == 2 {
            src4[3] = src4[2];
        }
        let mut d7 = [Point::new(0.0, 0.0); 7];
        chop_cubic_at2(&src4, te, &mut d7);
        println!(
            "chopc {}",
            d7.iter().map(|q| p(*q)).collect::<Vec<_>>().join(" ")
        );

        let (ca, cb, cc) = (zc(&mut s), zc(&mut s), zc(&mut s));
        let mut r3 = [NormalizedF32Exclusive::HALF; 3];
        let rn = find_unit_quad_roots(ca, cb, cc, &mut r3);
        let rs: Vec<String> = r3[..rn].iter().map(|r| h(r.get())).collect();
        println!("roots {} {}", rn, rs.join(" "));

        println!("qmc {}", h(find_quad_max_curvature(&src3).get()));
        let tn = tval(&mut s);
        println!(
            "qev {} {}",
            p(eval_quad_at(&src3, tn)),
            p(eval_quad_tangent_at(&src3, tn))
        );

        let mut tv = [NormalizedF32::ZERO; 3];
        let cm = find_cubic_max_curvature(&src4, &mut tv);
        let cms: Vec<String> = cm.iter().map(|r| h(r.get())).collect();
        println!("cmc {} {}", cm.len(), cms.join(" "));
        let tn = tval(&mut s);
        println!(
            "cev {} {}",
            p(eval_cubic_pos_at(&src4, tn)),
            p(eval_cubic_tangent_at(&src4, tn))
        );
        let mut ti = [NormalizedF32Exclusive::HALF; 3];
        let ci = find_cubic_inflections(&src4, &mut ti);
        let cis: Vec<String> = ci.iter().map(|r| h(r.get())).collect();
        println!("cinf {} {}", ci.len(), cis.join(" "));
        println!("ccusp {}", on_e(find_cubic_cusp(&src4)));

        // Conic: quad approximation and unit arcs.
        let k = next(&mut s) % 6;
        let cw = (next(&mut s) % 1000) as f32 / 1000.0 + 0.5;
        let ctol = ((next(&mut s) % 50) + 1) as f32 / 10.0;
        let cp0 = rpt(&mut s);
        let cp1 = rpt(&mut s);
        let cp2 = if k == 0 { cp0 } else { rpt(&mut s) };
        match AutoConicToQuads::compute(cp0, cp1, cp2, cw, ctol) {
            None => println!("acq none"),
            Some(ac) => {
                let n = 2 * ac.len as usize + 1;
                let ps: Vec<String> = ac.points[..n].iter().map(|q| p(*q)).collect();
                println!("acq {} {}", ac.len, ps.join(" "));
            }
        }

        let dir = if next(&mut s) % 2 == 0 {
            PathDirection::Cw
        } else {
            PathDirection::Ccw
        };
        let us = rpt(&mut s);
        let ue = rpt(&mut s);
        let ident = next(&mut s) % 2 == 0;
        let utr = if ident {
            Transform::new(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
        } else {
            rtr(&mut s)
        };
        let mut dst = [Conic::default(); 5];
        match Conic::build_unit_arc(us, ue, dir, utr, &mut dst) {
            None => println!("arc none"),
            Some(arc) => {
                let parts: Vec<String> = arc
                    .iter()
                    .map(|c| format!("{} {} {} {}", p(c.points[0]), p(c.points[1]), p(c.points[2]), h(c.weight)))
                    .collect();
                println!("arc {} {}", arc.len(), parts.join(" ; "));
            }
        }
    }
}
