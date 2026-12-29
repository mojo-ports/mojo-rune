// Minimal stand-in for the `rune_core` crate: the two items memo/cached/vrow.rs reaches for.
// It compiles upstream's fx.rs unchanged and re-exports std's thread_local! as tls::thread_local!.
#![allow(dead_code, unused)]

#[path = "../../../../upstream/src/crates/rune-core/src/fx.rs"]
pub mod fx;

pub mod tls {
    pub use std::thread_local;
}
