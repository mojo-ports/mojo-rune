// Golden driver: prints the same grid as cache_gauge_golden.mojo.
// The estimator below is copied verbatim from crates/rune-text-raster/src/atlas/cache_gauge.rs
// (the upstream file depends on procwatch, so it is not compiled as a module here).

pub fn hashbrown_map_bytes(cap: usize, entry_size: usize) -> usize {
    if cap == 0 {
        return 0;
    }
    let buckets = if cap < 8 {
        (cap + 1).next_power_of_two()
    } else {
        cap.saturating_mul(8).saturating_div(7).next_power_of_two()
    };
    buckets
        .saturating_mul(entry_size.saturating_add(1))
        .saturating_add(16)
}

fn main() {
    let caps: [usize; 14] = [0, 1, 2, 3, 7, 8, 9, 14, 15, 16, 100, 256, 2048, 32768];
    let sizes: [usize; 4] = [1, 8, 24, 48];
    for c in caps {
        for s in sizes {
            println!("{} {} {}", c, s, hashbrown_map_bytes(c, s));
        }
    }
    println!("lease_default 0");
    println!("lease_set 4096");
}
