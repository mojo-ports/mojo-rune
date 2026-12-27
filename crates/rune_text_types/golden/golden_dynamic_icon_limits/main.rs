#[derive(Clone, Copy, PartialEq, Eq)]
struct DynamicIconLimits {
    max_entries: usize,
    max_bytes: usize,
    shrink_min_capacity: usize,
}

impl DynamicIconLimits {
    const DEFAULT: Self = Self {
        max_entries: 512,
        max_bytes: 4 * 1024 * 1024,
        shrink_min_capacity: 32,
    };
}

fn main() {
    let defaults = DynamicIconLimits::DEFAULT;
    println!("{} {} {}", defaults.max_entries, defaults.max_bytes, defaults.shrink_min_capacity);
    let custom = DynamicIconLimits { max_entries: 1, max_bytes: 65537, shrink_min_capacity: 7 };
    println!("{} {} {}", custom.max_entries, custom.max_bytes, custom.shrink_min_capacity);
}
