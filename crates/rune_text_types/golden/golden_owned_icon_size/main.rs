use std::num::NonZeroU64;
use std::sync::Arc;

#[allow(dead_code)]
struct OwnedIconInner {
    id: NonZeroU64,
    name: Arc<str>,
    view: f32,
    body: Arc<str>,
    content_hash: u64,
}

fn approx_bytes(name: &str, body: &str) -> usize {
    std::mem::size_of::<OwnedIconInner>()
        .saturating_add(name.len())
        .saturating_add(body.len())
}

fn main() {
    for (name, body) in [("", ""), ("star", "<path/>"), ("猫", "🌙"), ("a\0b", "line\nbody")] {
        println!("{}", approx_bytes(name, body));
    }
}
