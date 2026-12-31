//! Minimal `rune_core` for the part 72.9 golden: the upstream blake3, fs and write-atomic code,
//! plus the time, sort and dirs items that `persistent/` uses. Not a port of rune_core.

#![allow(dead_code)]

pub mod blake3;
pub mod fs;

pub mod dirs {
    use std::path::PathBuf;

    /// Only the constructor shape used by `PersistentCache::open` (not run by the golden).
    pub struct AppDirs {
        cache: PathBuf,
    }

    impl AppDirs {
        pub fn new(_app_id: &str) -> Option<AppDirs> {
            None
        }

        pub fn cache(&self) -> PathBuf {
            self.cache.clone()
        }
    }
}

pub mod time {
    pub use std::time::{SystemTime, UNIX_EPOCH};

    pub fn system_now() -> SystemTime {
        SystemTime::now()
    }
}

pub mod sort {
    use std::cmp::Ordering;

    /// Sort by a strict "less than" predicate (the entries are distinct under it).
    pub fn small_sort_unstable_by<T, F: FnMut(&T, &T) -> bool>(v: &mut [T], mut less: F) {
        v.sort_by(|a, b| {
            if less(a, b) {
                Ordering::Less
            } else if less(b, a) {
                Ordering::Greater
            } else {
                Ordering::Equal
            }
        });
    }
}
