// Stand-in for the rune_core crate: only tls::thread_local (a re-export of std). Built as an rlib.
#![allow(dead_code)]
pub mod tls {
    pub use std::thread_local;
}
