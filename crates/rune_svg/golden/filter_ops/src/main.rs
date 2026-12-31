// Filter ops golden (step 69.4): Rust printer for upstream filter/ops.rs (feFlood, feOffset,
// feColorMatrix, feComposite, sRGB/linear pixmap maps, source alpha). main.mojo prints the same
// text; run.sh diffs them and the diff must be empty. ops.rs and blur.rs are included by path so
// their pub(crate) functions are reachable from this crate.
#![allow(dead_code)]

mod blit {
    pub mod pixmap {
        pub use rune_svg::blit::pixmap::*;
    }
}

mod limits {
    pub use rune_svg::limits::*;
}

mod compile {
    /// Copy of upstream compile/mod.rs `ColorMatrixOp` (pub(crate) there).
    #[derive(Clone, Debug)]
    pub(crate) enum ColorMatrixOp {
        Matrix([f32; 20]),
        Saturate(f32),
        HueRotate(f32),
        LuminanceToAlpha,
    }

    /// Copy of upstream compile/mod.rs `CompositeOp` (pub(crate) there).
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub(crate) enum CompositeOp {
        Over,
        In,
        Out,
        Atop,
        Xor,
        Lighter,
        Arithmetic { k1: f32, k2: f32, k3: f32, k4: f32 },
    }
}

#[path = "../../../../../upstream/src/crates/rune-svg/src/filter/blur.rs"]
mod blur;

#[path = "../../../../../upstream/src/crates/rune-svg/src/filter/ops.rs"]
mod ops;

use blit::pixmap::Pixmap;
use compile::{ColorMatrixOp, CompositeOp};
use limits::SvgError;
use ops::{
    fe_color_matrix, fe_composite, fe_flood, fe_offset, source_alpha, srgb_to_linear_pixmap,
};

const SIZES: [(u32, u32); 8] = [(1, 1), (1, 4), (4, 1), (5, 4), (7, 6), (3, 3), (9, 2), (16, 4)];
const ROUNDS: usize = 4;
const OFFSETS: [(f32, f32); 3] = [(1.0, 1.0), (-2.0, 0.0), (0.4, -0.6)];
const IDENTITY: [f32; 20] = [
    1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    1.0, 0.0,
];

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

fn line(name: String, res: Result<Pixmap, SvgError>) {
    match res {
        Ok(pm) => println!("{name}: {}", hx(pm.data())),
        Err(_) => println!("{name}: err"),
    }
}

fn main() {
    let mut s: u64 = 88172645463325252;
    for round in 0..ROUNDS {
        for (si, &(w, h)) in SIZES.iter().enumerate() {
            let tag = format!("{round}_{si}");
            let a = Pixmap::from_premul_vec(w, h, make_premul(&mut s, w, h)).unwrap();
            let b = Pixmap::from_premul_vec(w, h, make_premul(&mut s, w, h)).unwrap();

            let mut m = [0f32; 20];
            for v in m.iter_mut() {
                *v = gen_f32(&mut s);
            }
            let sat = gen_f32(&mut s);
            let hue = gen_f32(&mut s);
            let k = [gen_f32(&mut s), gen_f32(&mut s), gen_f32(&mut s), gen_f32(&mut s)];
            let col = [rnd(&mut s), rnd(&mut s), rnd(&mut s), rnd(&mut s)];

            line(format!("tolin_{tag}"), srgb_to_linear_pixmap(&a));
            line(format!("srcalpha_{tag}"), source_alpha(&a));
            line(format!("flood_{tag}"), fe_flood(w, h, col));
            line(format!("flood_fixed_{tag}"), fe_flood(w, h, [40, 80, 160, 200]));

            for (oi, &(dx, dy)) in OFFSETS.iter().enumerate() {
                line(format!("offset_{tag}_{oi}"), fe_offset(&a, dx, dy));
            }
            let gx = gen_f32(&mut s);
            let gy = gen_f32(&mut s);
            line(format!("offset_gen_{tag}"), fe_offset(&a, gx, gy));

            let cms = [
                ColorMatrixOp::Matrix(m),
                ColorMatrixOp::Matrix(IDENTITY),
                ColorMatrixOp::Saturate(0.5),
                ColorMatrixOp::Saturate(sat),
                ColorMatrixOp::HueRotate(90.0),
                ColorMatrixOp::HueRotate(hue),
                ColorMatrixOp::LuminanceToAlpha,
            ];
            for (ci, op) in cms.iter().enumerate() {
                line(format!("cmatrix_{tag}_{ci}"), fe_color_matrix(&a, op));
            }

            let ops_list = [
                CompositeOp::Over,
                CompositeOp::In,
                CompositeOp::Out,
                CompositeOp::Atop,
                CompositeOp::Xor,
                CompositeOp::Lighter,
                CompositeOp::Arithmetic { k1: 0.5, k2: 0.5, k3: 0.5, k4: 0.0 },
                CompositeOp::Arithmetic { k1: k[0], k2: k[1], k3: k[2], k4: k[3] },
            ];
            for (oi, op) in ops_list.iter().enumerate() {
                line(format!("composite_{tag}_{oi}"), fe_composite(&a, &b, *op));
            }
        }
    }
}
