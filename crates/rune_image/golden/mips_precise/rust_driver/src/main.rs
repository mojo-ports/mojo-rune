#![allow(dead_code, unused_imports)]
// Golden driver for step 72.6: compiles upstream mips/precise.rs unmodified (via #[path]) with the
// area.rs items it uses (copied verbatim into src/area.rs) and prints the same text as
// golden/mips_precise/golden_mips_precise.mojo. Build with `--features icc`.

#[derive(Debug)]
pub struct ImageError(pub String);

pub fn byte(v: f32) -> u8 {
    (v.clamp(0.0, 1.0) * 255.0).round() as u8
}

#[path = "../../../../../../upstream/src/crates/rune-image/src/mips/srgb.rs"]
mod srgb;
#[path = "../../../../../../upstream/src/crates/rune-image/src/mips/precise.rs"]
mod precise;
mod area;

use area::ResampleDims;

fn hex(out: &[u8]) -> String {
    out.iter().map(|b| format!("{b:02x}")).collect()
}

fn main() {
    let mut x: u64 = 1;
    let mut next = |m: u64| -> u64 {
        x = (x * 1103515245 + 12345) % 2147483648;
        (x >> 8) % m
    };
    for case in 0..1000u32 {
        let w = 1 + next(24) as u32;
        let h = 1 + next(24) as u32;
        let nw = 1 + next(w as u64) as u32;
        let nh = 1 + next(h as u64) as u32;
        let dims = ResampleDims { w, h, nw, nh };
        let src: Vec<u8> = (0..(w * h * 4)).map(|_| next(256) as u8).collect();
        let px: Vec<[u8; 4]> = src.chunks_exact(4).map(|c| [c[0], c[1], c[2], c[3]]).collect();
        let out = precise::downsample_opaque_f64_alive(dims, &px, &|| true).unwrap().unwrap();
        println!("opaque {case} {w} {h} {nw} {nh} {}", hex(&out));
        let out = precise::downsample_rgba_f64_alive::<[u8; 4], false>(dims, &px, &|| true).unwrap().unwrap();
        println!("rgba {case} {w} {h} {nw} {nh} {}", hex(&out));
        let out = precise::downsample_rgba_f64_alive::<[u8; 4], true>(dims, &px, &|| true).unwrap().unwrap();
        println!("premul {case} {w} {h} {nw} {nh} {}", hex(&out));
    }
}
