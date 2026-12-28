#![allow(dead_code, unused_imports)]
// Golden driver for step 73.15: compiles upstream ktx2/astc.rs unmodified and prints the same text as
// golden/ktx2_astc/golden_ktx2_astc.mojo. The crate-root `ImageError` and `blocks` module stand in for
// the upstream crate items that decode_image needs (decode_image itself is not driven here).

#[derive(Debug)]
pub struct ImageError(pub String);

pub mod blocks {
    pub fn checked_rgba_bytes(w: u32, h: u32, _max: u64) -> Result<usize, crate::ImageError> {
        Ok((w as usize) * (h as usize) * 4)
    }
}

#[path = "../../../../../../upstream/src/crates/rune-image/src/ktx2/astc.rs"]
mod astc;

const FOOTPRINTS: [(usize, usize); 8] = [(4, 4), (5, 4), (6, 6), (8, 5), (10, 10), (12, 12), (3, 3), (12, 10)];
const BLOCKS_PER_CASE: u64 = 64;

fn next(state: &mut u64) -> u64 {
    let mut x = *state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *state = x;
    x
}

fn fnv_update(h: &mut u64, bytes: &[u8]) {
    for &b in bytes {
        *h ^= u64::from(b);
        *h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
}

fn main() {
    for &(bw, bh) in FOOTPRINTS.iter() {
        for srgb in [false, true] {
            let seed = 0x9E37_79B9_7F4A_7C15u64 ^ ((bw as u64) << 8) ^ (bh as u64) ^ ((srgb as u64) << 40);
            let mut state = seed;
            let mut h: u64 = 0xcbf2_9ce4_8422_2325;
            for k in 0..BLOCKS_PER_CASE {
                let mut block = [0u8; 16];
                let r0 = next(&mut state);
                let r1 = next(&mut state);
                block[0..8].copy_from_slice(&r0.to_le_bytes());
                block[8..16].copy_from_slice(&r1.to_le_bytes());
                match k % 8 {
                    0 => {
                        // void-extent constant colour block
                        let lo = u64::from_le_bytes(block[0..8].try_into().unwrap());
                        let lo = (lo & !0x1FFu64) | 0x1FC;
                        block[0..8].copy_from_slice(&lo.to_le_bytes());
                    }
                    1 => block = [0u8; 16],
                    2 => block = [0xFFu8; 16],
                    _ => {}
                }
                let mut out = vec![[0u8; 4]; bw * bh];
                astc::decode_block(&block, bw, bh, srgb, &mut out);
                let flat: Vec<u8> = out.iter().flat_map(|p| p.iter().copied()).collect();
                fnv_update(&mut h, &flat);
            }
            println!("astc {bw}x{bh} srgb={} blocks={BLOCKS_PER_CASE} fnv={h:016x}", srgb as u8);
        }
    }
}
