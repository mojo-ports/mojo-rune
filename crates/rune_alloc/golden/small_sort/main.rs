// Golden reference: prints small_sort_unstable_by element order (ties included) for the Mojo port.
#![allow(dead_code)]

extern crate alloc;

#[path = "../../../../upstream/src/crates/rune-alloc/src/sort.rs"]
mod sort;

fn nx(s: &mut u64) -> u64 {
    let mut x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    x
}

fn main() {
    let mut r: u64 = 0x9E37_79B9_7F4A_7C15;
    let mut out = String::new();
    for _ in 0..1000 {
        let length = (nx(&mut r) % 300) as usize;
        let modulus = [3u64, 7, 50][(nx(&mut r) % 3) as usize];
        let mut v: Vec<(u64, u32)> = Vec::with_capacity(length);
        for i in 0..length {
            v.push((nx(&mut r) % modulus, i as u32));
        }
        sort::small_sort_unstable_by(&mut v, |a, b| a.0 < b.0);
        out.push_str(&format!("S {length}"));
        for (k, i) in &v {
            out.push_str(&format!(" {k}:{i}"));
        }
        out.push('\n');
    }
    print!("{out}");
}
