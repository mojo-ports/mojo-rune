use std::hash::{Hash, Hasher};

const K: u64 = 0xf135_7aea_2e62_a9c5;
const SEED1: u64 = 0x243f_6a88_85a3_08d3;
const SEED2: u64 = 0x1319_8a2e_0370_7344;
const PREVENT: u64 = 0xa409_3822_299f_31d0;

#[derive(Default)]
struct FxHasher(u64);

impl FxHasher {
    fn add(&mut self, n: u64) { self.0 = self.0.wrapping_add(n).wrapping_mul(K); }
    fn mul_mix(a: u64, b: u64) -> u64 {
        let p = (a as u128).wrapping_mul(b as u128);
        p as u64 ^ (p >> 64) as u64
    }
    fn hash_bytes(bytes: &[u8]) -> u64 {
        let len = bytes.len();
        let (mut s0, mut s1) = (SEED1, SEED2);
        if len <= 16 {
            if len >= 8 {
                s0 ^= u64::from_le_bytes(bytes[..8].try_into().unwrap());
                s1 ^= u64::from_le_bytes(bytes[len-8..].try_into().unwrap());
            } else if len >= 4 {
                s0 ^= u32::from_le_bytes(bytes[..4].try_into().unwrap()) as u64;
                s1 ^= u32::from_le_bytes(bytes[len-4..].try_into().unwrap()) as u64;
            } else if len > 0 {
                s0 ^= bytes[0] as u64;
                s1 ^= ((bytes[len-1] as u64) << 8) | bytes[len/2] as u64;
            }
        } else {
            let mut at = 0;
            while len - 1 - at >= 16 {
                let x = u64::from_le_bytes(bytes[at..at+8].try_into().unwrap());
                let y = u64::from_le_bytes(bytes[at+8..at+16].try_into().unwrap());
                let mixed = Self::mul_mix(s0 ^ x, PREVENT ^ y);
                s0 = s1;
                s1 = mixed;
                at += 16;
            }
            let suffix = len - 16;
            s0 ^= u64::from_le_bytes(bytes[suffix..suffix+8].try_into().unwrap());
            s1 ^= u64::from_le_bytes(bytes[suffix+8..].try_into().unwrap());
        }
        Self::mul_mix(s0, s1) ^ len as u64
    }
}

impl Hasher for FxHasher {
    fn finish(&self) -> u64 { self.0.rotate_left(26) }
    fn write(&mut self, bytes: &[u8]) { self.add(Self::hash_bytes(bytes)); }
    fn write_u8(&mut self, value: u8) { self.add(value as u64); }
    fn write_u32(&mut self, value: u32) { self.add(value as u64); }
}

fn canonical_view_bits(view: f32) -> u32 {
    if view == 0.0 { 0.0f32.to_bits() }
    else if view.is_nan() { f32::NAN.to_bits() }
    else { view.to_bits() }
}

fn content_hash(name: &str, view: f32, body: &str) -> u64 {
    let mut h = FxHasher::default();
    name.hash(&mut h);
    canonical_view_bits(view).hash(&mut h);
    body.hash(&mut h);
    h.finish()
}

fn main() {
    let entries = [
        ("", 0.0, ""),
        ("star", 24.0, "<path/>"),
        ("star", -0.0, "🌙"),
        ("a fairly long icon family name", 17.5, "<svg viewBox=\"0 0 32 32\"><path d=\"M0 0L32 32\"/></svg>"),
        ("a", f32::from_bits(0x7FC00001), "x"),
        ("a", f32::from_bits(0xFFC00002), "x"),
    ];
    for (name, view, body) in entries { println!("{}", content_hash(name, view, body)); }
}
