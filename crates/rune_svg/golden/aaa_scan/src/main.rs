// Aaa scan golden (step 69.1): Rust printer for aaa/scan.rs. Upstream geom.rs and scan.rs are
// included by path (scan has no public entry point, and the crate's aaa module is not ported yet),
// with rune_core resolving to rune-alloc for the sort helpers. main.mojo prints the same text;
// run.sh diffs them. Inputs come from a shared xorshift64 stream.
#![allow(dead_code, unused_imports)]

#[path = "../../../../../upstream/src/crates/rune-svg/src/geom.rs"]
mod geom;
#[path = "../../../../../upstream/src/crates/rune-svg/src/aaa/scan.rs"]
mod scan;

use geom::{Fill, Format, Origin, Placement};
use scan::{RenderPlan, ScanScratch, clear_surface, rasterize_segments};

const N_CASES: usize = 48;

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn hx(d: &[u8]) -> String {
    d.iter().map(|b| format!("{:02x}", b)).collect()
}

fn coord(s: &mut u64) -> f32 {
    ((next(s) % 1600) as f32) / 100.0 - 2.0
}

fn main() {
    let mut s: u64 = 88172645463325252;
    for i in 0..N_CASES {
        let w = 1 + (next(&mut s) % 12) as u32;
        let h = 1 + (next(&mut s) % 10) as u32;
        let subpixel = next(&mut s) % 2 == 1;
        let bottom = next(&mut s) % 2 == 1;
        let nonzero = next(&mut s) % 2 == 0;
        let crisp = next(&mut s) % 2 == 0;
        let cell = next(&mut s) % 2 == 0;
        let embolden = next(&mut s) % 2 == 0;
        let shift_x = (next(&mut s) % 5) as f32 - 2.0;
        let shift_y = (next(&mut s) % 5) as f32 - 2.0;
        let pitch_mode = next(&mut s) % 3;
        let pitch_extra = (next(&mut s) % 4) as usize;
        let nseg = 1 + next(&mut s) % 8;
        let mut segs: Vec<[f32; 4]> = Vec::new();
        for _ in 0..nseg {
            let a = coord(&mut s);
            let b = coord(&mut s);
            let c = coord(&mut s);
            let d = coord(&mut s);
            segs.push([a, b, c, d]);
        }
        let (format, channels) = if subpixel {
            (Format::Subpixel, 3usize)
        } else {
            (Format::Alpha, 1usize)
        };
        let row_bytes = w as usize * channels;
        let pitch: Option<usize> = if pitch_mode == 0 {
            None
        } else {
            Some(row_bytes + pitch_extra)
        };
        let stride = pitch.unwrap_or(row_bytes).max(row_bytes);
        let mut buf = vec![0u8; stride * h as usize];
        let plan = RenderPlan {
            placement: Placement { left: 0, top: 0, width: w, height: h },
            format,
            origin: if bottom { Origin::BottomLeft } else { Origin::TopLeft },
            fill: if nonzero { Fill::NonZero } else { Fill::EvenOdd },
            shift_x,
            shift_y,
            crisp_edges: crisp,
            embolden_aux: embolden,
            cell_accumulation: cell,
        };
        let mut scratch = ScanScratch::default();
        rasterize_segments(&segs, &plan, &mut scratch, &mut buf, pitch);
        println!("case {} {}", i, hx(&buf));

        let mut buf2 = vec![0xAAu8; stride * h as usize];
        clear_surface(&mut buf2, w, h, channels, pitch);
        println!("clear {} {}", i, hx(&buf2));
    }
}
