// Path checkpoint golden (step 69.16 S1): Rust printer for upstream path_stroke/mod.rs
// (PathBuilder::checkpoint and restore). The module is loaded from the upstream file itself, so
// the feature-gated pub(crate) items are reachable here; the shim below stands in for its
// `crate::geom` path. main.mojo prints the same text; the diff must be empty.
#![allow(dead_code, unused)]

mod geom {
    pub use rune_svg::geom::*;
}

#[path = "../../../../../upstream/src/crates/rune-svg/src/path_stroke/mod.rs"]
mod path_stroke;

use geom::Point;
use path_stroke::{PathBuilder, Verb};

const N: usize = 300;

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn coord(s: &mut u64) -> f32 {
    ((next(s) % 2001) as f32 - 1000.0) / 16.0
}

fn h(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn verb_char(v: Verb) -> char {
    match v {
        Verb::Move => 'M',
        Verb::Line => 'L',
        Verb::Quad => 'Q',
        Verb::Cubic => 'C',
        Verb::Conic => 'K',
        Verb::Close => 'Z',
    }
}

fn weight(k: u64) -> f32 {
    match k {
        0 => 0.5,
        1 => 2.0,
        2 => 0.25,
        3 => 1.0,
        4 => 0.0,
        _ => 3.0,
    }
}

fn op(b: &mut PathBuilder, s: &mut u64) {
    let kind = next(s) % 6;
    match kind {
        0 => {
            let x = coord(s);
            let y = coord(s);
            b.move_to(x, y);
        }
        1 => {
            let x = coord(s);
            let y = coord(s);
            b.line_to(x, y);
        }
        2 => {
            let x1 = coord(s);
            let y1 = coord(s);
            let x = coord(s);
            let y = coord(s);
            b.quad_to(x1, y1, x, y);
        }
        3 => {
            let x1 = coord(s);
            let y1 = coord(s);
            let x2 = coord(s);
            let y2 = coord(s);
            let x = coord(s);
            let y = coord(s);
            b.cubic_to(x1, y1, x2, y2, x, y);
        }
        4 => {
            let x1 = coord(s);
            let y1 = coord(s);
            let x = coord(s);
            let y = coord(s);
            let w = weight(next(s) % 6);
            b.conic_to(x1, y1, x, y, w);
        }
        _ => b.close(),
    }
}

fn dump(label: &str, b: &PathBuilder) {
    let verbs: String = b.verbs.iter().map(|v| verb_char(*v)).collect();
    let pts: Vec<String> = b.points.iter().map(|p| format!("{},{}", h(p.x), h(p.y))).collect();
    let ws: Vec<String> = b.weights.iter().map(|w| h(*w)).collect();
    println!("{} verbs={} points=[{}] weights=[{}]", label, verbs, pts.join(" "), ws.join(" "));
}

fn main() {
    for i in 0..N {
        let mut s: u64 = (i as u64 + 1) * 2654435761 + 12345;
        let mut b = PathBuilder::new();
        b.set_keep_conics(true);
        let nops = 1 + next(&mut s) % 6;
        for _ in 0..nops {
            op(&mut b, &mut s);
        }
        dump(&format!("pre {}", i), &b);
        let cp = b.checkpoint();
        let nmore = 1 + next(&mut s) % 6;
        for _ in 0..nmore {
            op(&mut b, &mut s);
        }
        dump(&format!("more {}", i), &b);
        b.restore(cp);
        dump(&format!("restored {}", i), &b);
        let x = coord(&mut s);
        let y = coord(&mut s);
        b.line_to(x, y);
        dump(&format!("after {}", i), &b);
    }
}
