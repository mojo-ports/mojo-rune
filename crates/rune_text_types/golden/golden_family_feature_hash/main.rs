use std::collections::BTreeMap;
use std::hash::{Hash, Hasher};

const SEED: u64 = 0x243f_6a88_85a3_08d3;
const K0: u64 = 0xbf58_476d_1ce4_e5b9;
const K1: u64 = 0x94d0_49bb_1331_11eb;
const H0: u64 = 0xa076_1d64_78bd_642f;
const H1: u64 = 0xe703_7ed1_a0b4_28db;
const H2: u64 = 0x8ebc_6af0_9c88_c6e3;
const H3: u64 = 0x5899_65cc_7537_4cc3;

#[derive(Default)]
struct KeyHasher(u64);

fn mix(mut x: u64) -> u64 {
    x ^= x >> 30;
    x = x.wrapping_mul(K0);
    x ^= x >> 27;
    x = x.wrapping_mul(K1);
    x ^ (x >> 31)
}

fn folded(a: u64, b: u64) -> u64 {
    let product = (a as u128).wrapping_mul(b as u128);
    product as u64 ^ (product >> 64) as u64
}

impl Hasher for KeyHasher {
    fn finish(&self) -> u64 { self.0 }
    fn write(&mut self, bytes: &[u8]) {
        let len = bytes.len();
        if len <= 16 {
            let (a, b) = if len >= 8 {
                (u64::from_le_bytes(bytes[..8].try_into().unwrap()), u64::from_le_bytes(bytes[len-8..].try_into().unwrap()))
            } else if len >= 4 {
                (u32::from_le_bytes(bytes[..4].try_into().unwrap()) as u64, u32::from_le_bytes(bytes[len-4..].try_into().unwrap()) as u64)
            } else if len > 0 {
                (((bytes[0] as u64) << 16) | ((bytes[len/2] as u64) << 8) | bytes[len-1] as u64, 0)
            } else { (0, 0) };
            let s = self.0;
            self.0 = folded(s ^ a ^ H0, b.wrapping_add(H1) ^ len as u64)
                ^ s.rotate_left(27).wrapping_add(a.wrapping_add(b.rotate_left(13)));
            return;
        }
        let mut s0 = self.0 ^ H0;
        let mut s1 = self.0.wrapping_add(H1);
        let mut chunks = bytes.chunks_exact(32);
        for chunk in &mut chunks {
            let w0 = u64::from_le_bytes(chunk[..8].try_into().unwrap());
            let w1 = u64::from_le_bytes(chunk[8..16].try_into().unwrap());
            let w2 = u64::from_le_bytes(chunk[16..24].try_into().unwrap());
            let w3 = u64::from_le_bytes(chunk[24..32].try_into().unwrap());
            s0 = folded(w0 ^ s0, w1.wrapping_add(H2)) ^ s0.rotate_left(27).wrapping_add(w0.wrapping_add(w1.rotate_left(13)));
            s1 = folded(w2 ^ s1, w3.wrapping_add(H3)) ^ s1.rotate_left(31).wrapping_add(w2.wrapping_add(w3.rotate_left(17)));
        }
        let rem = chunks.remainder();
        if rem.len() >= 17 {
            let r = &bytes[len-16..];
            let t0 = u64::from_le_bytes(r[..8].try_into().unwrap());
            let t1 = u64::from_le_bytes(r[8..].try_into().unwrap());
            s0 = folded(s0 ^ t0, H2) ^ s0.rotate_left(27).wrapping_add(t0);
            s1 = folded(s1 ^ t1, H3) ^ s1.rotate_left(31).wrapping_add(t1);
        } else if !rem.is_empty() {
            let r = &bytes[len-16..];
            let t0 = u64::from_le_bytes(r[..8].try_into().unwrap());
            let t1 = u64::from_le_bytes(r[8..].try_into().unwrap());
            s0 = folded(s0 ^ t0, H2) ^ s0.rotate_left(27).wrapping_add(t0);
            s1 = folded(s1 ^ t1, H3) ^ s1.rotate_left(31).wrapping_add(t1);
        }
        self.0 = folded(s0 ^ len as u64, H2) ^ folded(s1 ^ H1, H3) ^ s0.rotate_left(19).wrapping_add(s1);
    }
    fn write_u8(&mut self, i: u8) { self.write_u64(i as u64); }
    fn write_u16(&mut self, i: u16) { self.write_u64(i as u64); }
    fn write_usize(&mut self, i: usize) { self.write_u64(i as u64); }
    fn write_u64(&mut self, i: u64) { self.0 = mix(self.0.wrapping_add(SEED) ^ i); }
}

#[derive(Hash)]
struct Feature { tag: [u8; 4], value: u16 }

fn family_features_map_hash(map: &BTreeMap<String, Vec<Feature>>) -> u64 {
    if map.is_empty() { return 0; }
    let mut h = KeyHasher::default();
    0x6661_6d66_6561_7401u64.hash(&mut h);
    for (family, features) in map {
        family.hash(&mut h);
        features.hash(&mut h);
    }
    let value = h.finish();
    if value == 0 { 1 } else { value }
}

fn main() {
    let empty = BTreeMap::new();
    println!("empty {}", family_features_map_hash(&empty));
    let mut map = BTreeMap::new();
    map.insert("alpha".to_owned(), vec![
        Feature { tag: *b"kern", value: 1 },
        Feature { tag: *b"liga", value: 0 },
    ]);
    map.insert("βeta".to_owned(), vec![Feature { tag: *b"smcp", value: 3 }]);
    println!("map {}", family_features_map_hash(&map));
    let mut singleton = BTreeMap::new();
    singleton.insert("alpha".to_owned(), vec![Feature { tag: *b"kern", value: 1 }]);
    println!("singleton {}", family_features_map_hash(&singleton));
}
