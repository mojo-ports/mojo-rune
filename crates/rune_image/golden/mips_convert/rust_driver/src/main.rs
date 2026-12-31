#![allow(dead_code, unused_imports)]
// Golden driver for step 72.8: prints the same text as golden/mips_convert/golden_mips_convert.mojo.
// The Rust convert.rs and srgb.rs are compiled unmodified (see mips.rs). Inputs come from the same
// LCG as the Mojo driver.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ColorGamut {
    Srgb,
    DisplayP3,
    Bt2020,
}

#[derive(Debug)]
pub struct ImageError(pub String);

pub const MAX_SIDE: u32 = 8192;

mod mips;

use mips::convert::{
    convert_straight_bt2020_to_srgb, convert_straight_p3_to_srgb, downsample_premul_to_srgb,
    straight_rgba_for_gamut,
};

struct Lcg(u64);

impl Lcg {
    fn next(&mut self, m: u64) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        (self.0 >> 8) % m
    }
}

fn hex(out: &[u8]) -> String {
    out.iter().map(|b| format!("{b:02x}")).collect()
}

fn gamut_of(gi: usize) -> ColorGamut {
    match gi {
        0 => ColorGamut::Srgb,
        1 => ColorGamut::DisplayP3,
        _ => ColorGamut::Bt2020,
    }
}

fn main() {
    let mut rng = Lcg(1);
    for idx in 0..1000usize {
        let n = 1 + rng.next(16) as usize;
        let mut px: Vec<u8> = (0..n * 4).map(|_| rng.next(256) as u8).collect();
        for p in 0..n {
            let sel = rng.next(4);
            px[p * 4 + 3] = match sel {
                0 => 0,
                1 => 255,
                _ => rng.next(256) as u8,
            };
        }
        for gi in 0..3usize {
            let out = straight_rgba_for_gamut(&px, gamut_of(gi));
            println!("straight {gi} {idx} {}", hex(&out));
        }
        let mut p3 = px.clone();
        convert_straight_p3_to_srgb(&mut p3);
        println!("p3 {idx} {}", hex(&p3));
        let mut bt = px.clone();
        convert_straight_bt2020_to_srgb(&mut bt);
        println!("bt2020 {idx} {}", hex(&bt));
        for gi in 0..3usize {
            let (w, h, out) =
                downsample_premul_to_srgb(n as u32, 1, &px, n as u32, 1, gamut_of(gi)).unwrap();
            println!("premul {gi} {idx} {w} {h} {}", hex(&out));
        }
    }
}
