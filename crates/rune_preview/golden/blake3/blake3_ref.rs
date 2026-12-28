// Rust reference for golden/blake3: compiles upstream rune-preview's blake3.rs unchanged via #[path].
// Build: rustc -O --edition 2021 blake3_ref.rs -o scratch/blake3_ref
#![allow(dead_code)]
#[path = "../../../../upstream/src/crates/rune-preview/src/blake3.rs"]
mod blake3;

struct Lcg(u64);
impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        self.0 >> 33
    }
}

fn gen(rng: &mut Lcg, n: usize) -> Vec<u8> {
    (0..n).map(|_| (rng.next() & 0xff) as u8).collect()
}

fn main() {
    let mut rng = Lcg(0x5EED_B1A3_0143_0001);
    let mut lens: Vec<usize> = (0..=2200).collect();
    lens.extend([4095, 4096, 4097, 8192, 65536, 65537, 1 << 20, (1 << 20) + 3]);
    for n in lens {
        let data = gen(&mut rng, n);
        println!("one {} {}", n, blake3::hash_hex(&data));
    }
    let splits = [1usize, 7, 63, 64, 65, 1000, 1023, 1024, 1025];
    for n in [0usize, 1, 64, 65, 1024, 1025, 2048, 3000, 5000, 70000] {
        let data = gen(&mut rng, n);
        for s in splits {
            let mut h = blake3::Hasher::new();
            for piece in data.chunks(s) {
                h.update(piece);
            }
            println!("inc {} {} {}", n, s, h.finalize_hex());
        }
    }
}
