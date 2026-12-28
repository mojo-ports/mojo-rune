#![allow(dead_code, unused_imports)]
// Golden driver for step 72.4: compiles upstream mips/srgb.rs unmodified and prints the same text as
// golden/mips_srgb/golden_mips_srgb.mojo. `byte` is copied verbatim from upstream mips.rs (line 765).
// Floats are printed as raw bit patterns (`to_bits()`). Build with `--features icc` so that
// encode_linear_clamped is compiled, as it is in the Mojo port.

mod mips {
    pub(super) fn byte(v: f32) -> u8 {
        (v.clamp(0.0, 1.0) * 255.0).round() as u8
    }

    #[path = "../../../../../../upstream/src/crates/rune-image/src/mips/srgb.rs"]
    pub mod srgb;

    use self::srgb::SRGB;

    pub fn dump() {
        let s = &*SRGB;
        for i in 0..256usize {
            println!("decode {i} {:08x}", s.decode[i].to_bits());
        }
        for i in 0..256usize {
            println!("decode_u16 {i} {}", s.decode_u16[i]);
        }
        for i in 0..=20000i32 {
            let v = (i as f32 - 2000.0) / 16384.0;
            println!("encode_opaque {:08x} {}", v.to_bits(), s.encode_opaque(v));
            println!("encode_linear {:08x} {}", v.to_bits(), s.encode_linear_clamped(v));
        }
        for a in (0..256usize).step_by(3) {
            for i in (0..=20000i32).step_by(37) {
                let v = (i as f32 - 2000.0) / 16384.0;
                println!("encode {:08x} {a} {}", v.to_bits(), s.encode(v, a as u8));
            }
        }
        for v in (0..=65535u32).step_by(7) {
            println!("encode_u16_opaque {v} {}", s.encode_u16_opaque(v as u16));
        }
        for a in (0..256usize).step_by(5) {
            for v in (0..=65535u32).step_by(97) {
                println!("encode_u16 {v} {a} {}", s.encode_u16(v as u16, a as u8));
            }
        }
    }
}

fn main() {
    mips::dump();
}
