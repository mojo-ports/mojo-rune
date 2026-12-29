#![allow(dead_code, unused)]

#[path = "blake3.rs"]
mod blake3;

fn official_input(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8).collect()
}

fn main() {
    // These cases force Mojo's stripe merge with a non-power-of-two base and exercise both
    // two-worker and four-worker layouts. Rust's public streaming API hashes the same bytes.
    for (prefix_chunks, batches, tail_len) in [(1usize, 2usize, 1usize), (15, 65, 3085)] {
        let prefix_len = prefix_chunks * 1024;
        let batch_len = batches * 4 * 1024;
        let input = official_input(prefix_len + batch_len + tail_len);
        let mut hasher = blake3::Hasher::new();
        hasher.update(&input[..prefix_len]);
        hasher.update(&input[prefix_len..]);
        println!("case {} {} {} {}", prefix_chunks, batches, tail_len, hasher.finalize().to_hex());
    }
}
