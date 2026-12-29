// Rust reference for crates/rune_text_raster/golden/shared_shelf/shelf_golden.mojo.
// Drives the upstream Shelf with the same xorshift operation stream as the Mojo driver.
// Usage: cargo run --quiet --manifest-path crates/rune_text_raster/golden/shared_shelf/rust/Cargo.toml

use rune_text_raster::atlas::AtlasGlyph;
use rune_text_raster::atlas::shelf::{Shelf, Use};

const CASES: usize = 1000;
const STEPS: usize = 120;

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

    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

#[derive(Clone, Copy)]
struct Placed {
    x: u32,
    y: u32,
    w: u32,
    h: u32,
}

fn use_name(u: Use) -> &'static str {
    match u {
        Use::Idle => "idle",
        Use::LastFrame => "last",
        Use::ThisFrame => "this",
    }
}

fn state(s: &Shelf) -> String {
    let rows = match s.used_rows() {
        Some((a, b)) => format!("{} {}", a, b),
        None => "none".to_string(),
    };
    format!(
        "x={} y={} h={} used={} full={} evicted={} age={} live={} packed={} last={} ne={} rows={}",
        s.x,
        s.y,
        s.h,
        use_name(s.used),
        s.full as u8,
        s.evicted as u8,
        s.age,
        s.live_texels,
        s.packed_texels,
        s.last_active_live_texels(),
        s.non_empty() as u8,
        rows
    )
}

fn main() {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    for case in 0..CASES {
        // Every fourth case never resets and uses large masks, so shelves fill up and alloc returns None.
        let quiet = case % 4 == 0;
        let age0 = rng.below(1000);
        let mut shelf = Shelf::new(age0);
        let mut placed: Vec<Placed> = Vec::new();
        println!("case {} age {}", case, age0);
        for step in 0..STEPS {
            let op = rng.below(64);
            let op = if quiet && op >= 61 { op % 61 } else { op };
            match op {
                0..=55 => {
                    let cap = if rng.below(3) == 0 || quiet { 300 } else { 40 };
                    let w = 1 + rng.below(cap) as u32;
                    let h = 1 + rng.below(cap) as u32;
                    match shelf.alloc(w, h) {
                        Some((x, y)) => {
                            placed.push(Placed { x, y, w, h });
                            println!("step {} alloc {} {} => {} {}", step, w, h, x, y);
                        }
                        None => println!("step {} alloc {} {} => none", step, w, h),
                    }
                }
                56..=59 => {
                    if placed.is_empty() {
                        println!("step {} forget none", step);
                    } else {
                        let idx = rng.below(placed.len() as u64) as usize;
                        let g = placed.remove(idx);
                        let glyph = AtlasGlyph::new(0, g.x, g.y, g.w, g.h, 0, 0, false);
                        shelf.forget(glyph);
                        println!("step {} forget {} {} {}", step, g.x, g.y, g.w * g.h);
                    }
                }
                60 => {
                    shelf.end_frame();
                    println!("step {} end_frame", step);
                }
                61 => {
                    let age = rng.below(1000);
                    shelf.reset_keeping_capacity(age);
                    placed.clear();
                    println!("step {} reset_keeping_capacity {}", step, age);
                }
                62 => {
                    shelf.trim_unused();
                    println!("step {} trim_unused", step);
                }
                _ => {
                    let age = rng.below(1000);
                    shelf.reset(age);
                    placed.clear();
                    println!("step {} reset {}", step, age);
                }
            }
            println!("{}", state(&shelf));
        }
    }
}
