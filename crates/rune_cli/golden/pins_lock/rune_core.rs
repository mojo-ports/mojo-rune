// Shim crate for `rune_core::sort::small_sort_unstable_by`, the only rune-core item that
// pins/lock.rs uses. The rune-alloc sort is replaced by a std sort: the sorted items are strings,
// and equal strings are identical, so the unstable order is unobservable.
pub mod sort {
    use std::cmp::Ordering::{Equal, Greater, Less};

    pub fn small_sort_unstable_by<T, F>(v: &mut [T], mut lt: F)
    where
        F: FnMut(&T, &T) -> bool,
    {
        v.sort_by(|a, b| {
            if lt(a, b) {
                Less
            } else if lt(b, a) {
                Greater
            } else {
                Equal
            }
        });
    }
}
