#![allow(dead_code, unused_imports)]
// Golden driver for step 73.18: compiles upstream ktx2/zstd/mod.rs unmodified (with tables.rs via
// its own `mod tables;`) and prints the same text as golden/ktx2_zstd_tables/golden_ktx2_zstd_tables.mojo.
// The crate-root `ImageError` stands in for upstream `crate::ImageError`.

#[derive(Debug)]
pub struct ImageError(pub String);

#[path = "../../../../../../upstream/src/crates/rune-image/src/ktx2/zstd/mod.rs"]
mod zstd;

const DIR: &str = "../fixtures/";

fn fnv(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for &b in bytes {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0000_0100_0000_01b3);
    }
    h
}

fn main() {
    let manifest = std::fs::read_to_string(format!("{DIR}cases.txt")).unwrap();
    for name in manifest.lines().filter(|l| !l.trim().is_empty()) {
        let input = std::fs::read(format!("{DIR}{name}")).unwrap();
        let mut dst = vec![0u8; 4 << 20];
        match zstd::decompress_into(&input, &mut dst) {
            Ok(n) => println!("case {name} ok len={n} fnv={:016x}", fnv(&dst[..n])),
            Err(e) => println!("case {name} err {:?}", e),
        }
    }
}
