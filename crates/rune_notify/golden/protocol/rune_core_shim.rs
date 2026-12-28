// Golden-only stand-in for the rune-core sort helper used by protocol.rs (not a port).
// Output is identical to upstream for a total order, which (key, value) pairs are.
pub mod sort {
    use std::cmp::Ordering;
    pub fn small_sort_unstable_by<T, F: FnMut(&T, &T) -> bool>(v: &mut [T], mut is_less: F) {
        v.sort_unstable_by(|a, b| {
            if is_less(a, b) {
                Ordering::Less
            } else if is_less(b, a) {
                Ordering::Greater
            } else {
                Ordering::Equal
            }
        });
    }
}
