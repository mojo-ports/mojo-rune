#![allow(dead_code, unused_imports)]
// Golden driver for part 72.5 (mips harness). Compiles upstream mips/srgb.rs and mips/halve.rs
// unmodified (via #[path]) and prints the same text as golden/mips/golden_mips.mojo.
// Build: rustc --edition 2024 -O src/main.rs -o <out>   (run.sh does this in a temp dir).

// Copy of upstream mips.rs `byte` (pub(super) there; the crate root plays the role of `mips`).
pub(crate) fn byte(v: f32) -> u8 { (v.clamp(0.0, 1.0) * 255.0).round() as u8 }

#[path = "../../../../../../upstream/src/crates/rune-image/src/mips/srgb.rs"]
mod srgb;
#[path = "../../../../../../upstream/src/crates/rune-image/src/mips/halve.rs"]
mod halve;

fn hex(out: &[u8]) -> String {
    out.iter().map(|b| format!("{b:02x}")).collect()
}

fn main() {
    let tab = &*srgb::SRGB;
    let mut x: u64 = 1;
    let mut next = |m: u64| -> u64 {
        x = (x * 1103515245 + 12345) % 2147483648;
        (x >> 8) % m
    };
    for case in 0..1000u32 {
        let w = 1 + next(24) as u32;
        let h = 1 + next(24) as u32;
        let mode = case % 4;
        let mut src: Vec<u8> = Vec::with_capacity((w * h * 4) as usize);
        for _ in 0..(w * h) {
            src.push(next(256) as u8);
            src.push(next(256) as u8);
            src.push(next(256) as u8);
            let a = match mode {
                0 => next(256) as u8,
                1 => 255,
                2 => 0,
                _ => if next(2) == 0 { 0 } else { 255 },
            };
            src.push(a);
        }
        let nh = (h / 2).max(1);
        for straight in [true, false] {
            let mut out: Vec<u8> = Vec::new();
            let mut y = 0u32;
            while y < nh {
                let end = (y + 32).min(nh);
                halve::downsample_mip_rows(w, h, &src, straight, y..end, &mut out, tab);
                y = end;
            }
            let tag = if straight { "straight" } else { "premul" };
            println!("{tag} {case} {w} {h} {} {}", mode, hex(&out));
        }
    }
}
