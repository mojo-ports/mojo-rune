// Golden driver for crates/rune_text_raster/icon/convex/geom.mojo.
// geom.rs is copied unchanged next to this file by run.sh (it has no crate dependencies).
// Inputs are exact multiples of 1/16 in [-60, 60); the xorshift64 generator and call order match
// the Mojo driver. Floats are printed as their bit patterns so the diff is exact.
#![allow(dead_code)]
mod geom;
use geom::{V, cubic_log2, cubic_points, distance_to_segment_sqd, max_vertices, nearly_equal, nearly_zero, quadratic_log2, quadratic_points};

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn coord(&mut self) -> f32 {
        ((self.next() % 1920) as i64 - 960) as f32 / 16.0
    }
    fn point(&mut self) -> V {
        let x = self.coord();
        let y = self.coord();
        V::new(x, y)
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

const TOLS: [f32; 4] = [0.25, 0.5, 1.0, 4.0];
const PRECS: [f32; 4] = [0.25, 1.0, 2.0, 0.5];

fn main() {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    for i in 0..2000 {
        let a = rng.point();
        let b = rng.point();
        let c = rng.point();
        let d = rng.point();
        let len = (rng.coord()).abs() * 0.5;
        let mut v = a;
        let ok = v.set_length(len);
        println!("sl {} {} {} {}", ok as u8, v.x.to_bits(), v.y.to_bits(), len.to_bits());
        let mut w = b;
        let ok2 = w.normalize();
        println!("nz {} {} {}", ok2 as u8, w.x.to_bits(), w.y.to_bits());
        let side = if i % 2 == 0 { 1 } else { -1 };
        let o = a.orthog(side);
        println!("or {} {}", o.x.to_bits(), o.y.to_bits());
        println!("dot {} {} {}", a.dot(b).to_bits(), a.cross(b).to_bits(), a.distance_sqd(c).to_bits());
        println!("dseg {}", distance_to_segment_sqd(a, b, c).to_bits());
        let prec = PRECS[i % 4];
        println!("qlog {}", quadratic_log2(prec, [a, b, c]));
        println!("clog {}", cubic_log2(prec, [a, b, c, d]));
        println!("mv {}", max_vertices(rng.below(14) as u32));
        println!("nearly {} {} {}", nearly_zero(a.x / 1000.0) as u8, nearly_zero(a.x / 16.0) as u8, nearly_equal(a.x, b.x) as u8);
    }
    for i in 0..400 {
        let a = rng.point();
        let b = rng.point();
        let c = rng.point();
        let d = rng.point();
        let tol = TOLS[i % 4];
        let left = rng.below(12) as u32;
        let mut out = Vec::new();
        quadratic_points(a, b, c, tol * tol, &mut out, left);
        print!("qpts {}", out.len());
        for p in &out {
            print!(" {} {}", p.x.to_bits(), p.y.to_bits());
        }
        println!();
        let mut out3 = Vec::new();
        cubic_points(a, b, c, d, tol * tol, &mut out3, left);
        print!("cpts {}", out3.len());
        for p in &out3 {
            print!(" {} {}", p.x.to_bits(), p.y.to_bits());
        }
        println!();
    }
}
