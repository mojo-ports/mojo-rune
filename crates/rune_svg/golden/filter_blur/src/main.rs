// Filter blur golden (step 69.3): Rust printer for upstream filter/blur.rs. main.mojo prints the same
// text; run.sh diffs them and the diff must be empty. The blur module is included by path so its
// pub(crate) functions are reachable from this crate; the pixmap and budget types come from rune-svg.
#![allow(dead_code)]

mod blit {
    pub mod pixmap {
        pub use rune_svg::blit::pixmap::*;
    }
}

mod limits {
    pub use rune_svg::limits::*;
}

#[path = "../../../../../upstream/src/crates/rune-svg/src/filter/blur.rs"]
mod blur;

use blit::pixmap::Pixmap;
use limits::{CompileBudget, SvgError};

const SIZES: [(u32, u32); 10] = [
    (1, 1),
    (1, 8),
    (8, 1),
    (5, 4),
    (7, 5),
    (12, 3),
    (9, 2),
    (3, 11),
    (16, 4),
    (6, 6),
];
const SIGMAS: [(f32, f32); 8] = [
    (0.0, 0.0),
    (0.0, 1.5),
    (1.5, 0.0),
    (0.5, 2.0),
    (1.0, 1.0),
    (1.2, 3.7),
    (4.0, 0.8),
    (10.0, 2.5),
];
const OFFSETS: [(f32, f32); 3] = [(1.0, 1.0), (-2.0, 0.0), (0.4, -0.6)];
const COLOR: [u8; 4] = [40, 80, 160, 200];

fn next(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn rnd(s: &mut u64) -> u8 {
    (next(s) & 0xff) as u8
}

// Float by bit pattern: sign and mantissa are random, the exponent is drawn from 2^-7..2^8.
fn gen_f32(s: &mut u64) -> f32 {
    let e = 120 + (next(s) % 16) as u32;
    let raw = next(s) as u32;
    f32::from_bits((raw & 0x807F_FFFF) | (e << 23))
}

fn hx(d: &[u8]) -> String {
    d.iter().map(|b| format!("{:02x}", b)).collect()
}

fn make_premul(s: &mut u64, w: u32, h: u32) -> Vec<u8> {
    let n = (w * h) as usize;
    let mut v = Vec::with_capacity(n * 4);
    for _ in 0..n {
        let k = next(s) % 4;
        let a = match k {
            0 => 0,
            1 => 255,
            2 => 128,
            _ => rnd(s),
        };
        let mut px = [rnd(s), rnd(s), rnd(s), a];
        for c in 0..3 {
            px[c] = px[c].min(a);
        }
        v.extend_from_slice(&px);
    }
    v
}

fn line(name: String, res: Result<Pixmap, SvgError>, b: &CompileBudget) {
    match res {
        Ok(pm) => println!(
            "{name}: {} {} {} {}",
            hx(pm.data()),
            b.live_alloc_bytes,
            b.peak_alloc_bytes,
            b.alloc_bytes_used
        ),
        Err(_) => println!(
            "{name}: err {} {} {}",
            b.live_alloc_bytes, b.peak_alloc_bytes, b.alloc_bytes_used
        ),
    }
}

fn main() {
    let mut s: u64 = 88172645463325252;
    for (si, &(w, h)) in SIZES.iter().enumerate() {
        let plane = (w * h * 4) as u64;
        let raw = make_premul(&mut s, w, h);
        let pm = Pixmap::from_premul_vec(w, h, raw).unwrap();
        let mut pairs: Vec<(f32, f32)> = SIGMAS.to_vec();
        for _ in 0..8 {
            let a = gen_f32(&mut s);
            let b = gen_f32(&mut s);
            pairs.push((a, b));
        }
        for (gi, &(sx, sy)) in pairs.iter().enumerate() {
            for mode in 0..2u32 {
                let mk = || {
                    let mut b = CompileBudget::root();
                    if mode == 1 {
                        b.max_alloc_bytes = plane * 2;
                    }
                    b
                };
                let mut b = mk();
                let r = blur::gaussian_blur(&pm, sx, sy, &mut b);
                line(format!("blur_{si}_{gi}_{mode}"), r, &b);
                let mut b = mk();
                let r = blur::gaussian_blur_no_acc(&pm, sx, sy, &mut b);
                line(format!("noacc_{si}_{gi}_{mode}"), r, &b);
                let mut b = mk();
                let r = blur::gaussian_blur_owned(pm.clone(), sx, sy, &mut b);
                line(format!("owned_{si}_{gi}_{mode}"), r, &b);
                let mut b = mk();
                let r = blur::gaussian_blur_owned_no_acc(pm.clone(), sx, sy, &mut b);
                line(format!("ownednoacc_{si}_{gi}_{mode}"), r, &b);
            }
        }
        for (oi, &(dx, dy)) in OFFSETS.iter().enumerate() {
            for (gi, &(sx, sy)) in pairs.iter().enumerate() {
                let mut b = CompileBudget::root();
                let r = blur::drop_shadow(&pm, dx, dy, sx, sy, COLOR, &mut b);
                line(format!("shadow_{si}_{oi}_{gi}"), r, &b);
                let mut b = CompileBudget::root();
                let r = blur::drop_shadow_no_acc(&pm, [dx, dy], [sx, sy], COLOR, &mut b);
                line(format!("shadownoacc_{si}_{oi}_{gi}"), r, &b);
            }
        }
    }
}
