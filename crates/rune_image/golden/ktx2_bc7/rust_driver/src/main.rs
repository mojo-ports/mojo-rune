#![allow(dead_code, unused_imports)]
// Golden driver for step 73.15: compiles upstream ktx2/bc7.rs unmodified and prints the same text as
// golden/ktx2_bc7/golden_ktx2_bc7.mojo. The crate-root `ImageError` and `blocks` module stand in for
// the upstream crate items that decode_image needs (decode_image itself is not driven here).

#[derive(Debug)]
pub struct ImageError(pub String);

pub mod blocks {
    pub fn checked_rgba_bytes(w: u32, h: u32, _max: u64) -> Result<usize, crate::ImageError> {
        Ok((w as usize) * (h as usize) * 4)
    }
}

#[path = "../../../../../../upstream/src/crates/rune-image/src/ktx2/bc7.rs"]
mod bc7;

const SEEDS: [u64; 3] = [0x9E37_79B9_7F4A_7C15, 0x0123_4567_89AB_CDEF, 0xDEAD_BEEF_F00D_1234];
const BLOCKS_PER_CASE: u64 = 4096;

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
    for (i, &seed) in SEEDS.iter().enumerate() {
        let mut state = seed;
        let mut h: u64 = 0xcbf2_9ce4_8422_2325;
        for k in 0..BLOCKS_PER_CASE {
            let mut block = [0u8; 16];
            let r0 = next(&mut state);
            let r1 = next(&mut state);
            block[0..8].copy_from_slice(&r0.to_le_bytes());
            block[8..16].copy_from_slice(&r1.to_le_bytes());
            if k % 16 == 0 {
                block = [0u8; 16];
            }
            let out = bc7::decode_block(&block);
            let flat: Vec<u8> = out.iter().flat_map(|p| p.iter().copied()).collect();
            fnv_update(&mut h, &flat);
        }
        println!("bc7 case={i} blocks={BLOCKS_PER_CASE} fnv={h:016x}");
    }
}
