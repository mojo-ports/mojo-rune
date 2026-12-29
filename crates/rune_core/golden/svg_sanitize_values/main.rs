#![allow(dead_code, unused_imports)]

// Stubs for the two crate-level hooks that svg_sanitize/scratch.rs imports. The golden never
// touches the thread-local scratch, so the hooks are no-ops.
pub mod rest_hooks {
    pub fn register_thread_rest_hook(_: fn()) {}
    pub fn register_thread_trim_hook(_: fn()) {}
}

pub mod tls {
    pub use std::thread_local;
}

#[path = "svg_sanitize/mod.rs"]
mod svg_sanitize;

fn main() {
    svg_sanitize::golden_probe::run()
}
