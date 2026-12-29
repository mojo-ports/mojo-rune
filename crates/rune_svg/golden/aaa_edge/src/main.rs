// Aaa edge golden (step 69.8): Rust printer for aaa/edge.rs (build_edges_into over generated
// paths). main.mojo prints the same text; run.sh diffs them. Upstream geom.rs, path_stroke and
// aaa/edge.rs are included by path because the aaa module is private in the crate. Inputs come
// from a shared xorshift64 stream and exact dyadic coordinates.
#![allow(dead_code, unused_imports)]

#[path = "../../../../../upstream/src/crates/rune-svg/src/geom.rs"]
mod geom;
#[path = "../../../../../upstream/src/crates/rune-svg/src/path_stroke/mod.rs"]
mod path_stroke;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/edge.rs"]
mod edge;

use edge::{Edge, EdgeList, Kind, build_edges_into};
use path_stroke::PathBuilder;

const N: usize = 1000;

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn coord(s: &mut u64) -> f32 {
    ((next(s) % 2001) as f32 - 1000.0) / 8.0
}

fn kind_n(k: Kind) -> i32 {
    match k {
        Kind::Line => 0,
        Kind::Quad => 1,
        Kind::Cubic => 2,
    }
}

fn print_edge(e: &Edge) {
    println!(
        "{} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {} {}",
        e.next, e.prev, e.x, e.dx, e.upper_x, e.y, e.upper_y, e.lower_y, e.dy,
        kind_n(e.kind), e.curve_count, e.curve_shift, e.winding,
        e.qx, e.qy, e.qdx, e.qdy, e.qddx, e.qddy, e.qdddx, e.qdddy,
        e.last_x, e.last_y, e.snapped_x, e.snapped_y, e.to_fixed_shift
    );
}

fn main() {
    let mut s: u64 = 88172645463325252;
    for i in 0..N {
        let mut b = PathBuilder::new();
        let nops = 1 + next(&mut s) % 8;
        for _ in 0..nops {
            match next(&mut s) % 7 {
                0 | 1 => {
                    let (x, y) = (coord(&mut s), coord(&mut s));
                    b.move_to(x, y);
                }
                2 | 3 => {
                    let (x, y) = (coord(&mut s), coord(&mut s));
                    b.line_to(x, y);
                }
                4 => {
                    let v = [coord(&mut s), coord(&mut s), coord(&mut s), coord(&mut s)];
                    b.quad_to(v[0], v[1], v[2], v[3]);
                }
                5 => {
                    let v = [coord(&mut s), coord(&mut s), coord(&mut s), coord(&mut s), coord(&mut s), coord(&mut s)];
                    b.cubic_to(v[0], v[1], v[2], v[3], v[4], v[5]);
                }
                _ => b.close(),
            }
        }
        match b.finish() {
            None => println!("case {} none", i),
            Some(p) => {
                let mut list = EdgeList::new_stack();
                build_edges_into(&p, &mut list);
                let edges = list.as_mut_slice();
                println!("case {} n={}", i, edges.len());
                for e in edges.iter() {
                    print_edge(e);
                }
            }
        }
    }
}
