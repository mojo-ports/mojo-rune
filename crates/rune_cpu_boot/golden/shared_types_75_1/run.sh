#!/bin/sh
# Golden check for part 75.1 (shared types). Builds golden_rust.rs against a scratch copy of the
# upstream workspace in which the crate-private items it prints are made public (upstream/ is not
# edited), runs it, runs golden.mojo, and compares the two outputs byte for byte.
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ws="$tmp/ws"
mkdir -p "$ws"
rsync -a --exclude target "$repo/upstream/src/" "$ws/"
crate="$ws/crates/rune-cpu-boot"
find "$crate/src" -name '*.rs' -exec perl -pi -e 's/pub\((super|crate|in [^)]*)\)/pub/g' {} +
perl -pi -e 's/^mod cache;/pub mod cache;/; s/^mod pool;/pub mod pool;/' "$crate/src/lib.rs"
perl -pi -e 's/^mod cutout;/pub mod cutout;/; s/^use cutout::/pub use cutout::/; s/^    (start|index): Vec<u32>,/    pub $1: Vec<u32>,/' "$crate/src/bin.rs"
perl -pi -e 's/^const MAX_INLINE_CUTOUT_HOLES/pub const MAX_INLINE_CUTOUT_HOLES/' "$crate/src/bin/cutout.rs"
perl -pi -e 's/^    (entries|by_key|bytes|budget|frame_stamp|next_gen|hits|misses|rasterized_primitives|evictions): /    pub $1: /; s/^    slot: u32,$/    pub slot: u32,/' "$crate/src/cache.rs"
cat >> "$crate/src/cache.rs" <<'RS'
// Scratch-only sample constructor for the golden: CacheEntry's private fields are set here, inside the module.
impl CacheEntry {
    pub fn sample() -> CacheEntry {
        CacheEntry {
            key: (7u64, 9u64),
            generation: 3,
            width: 16,
            height: 8,
            px: Vec::new(),
            opaque: true,
            has_glyphs: false,
            atlas_resets: 0,
            image_hash: None,
            flags: CacheFlags { srgb_blend: false, smoothing: None, fade_stops: [0, 0], dither: false, spatial_hash: 0 },
            last_used: 5,
        }
    }
}
RS
perl -pi -e 's/^    fn bytes\(&self\)/    pub fn bytes(&self)/; s/^    (key|generation|has_glyphs|last_used): /    pub $1: /' "$crate/src/cache.rs"
mkdir -p "$crate/examples"
cp "$dir/golden_rust.rs" "$crate/examples/shared_types_75_1.rs"
(cd "$ws/crates/rune-cpu-boot" && CARGO_TARGET_DIR="$tmp/target" cargo run --offline --locked -q --features test-hooks --example shared_types_75_1 > "$tmp/rust.txt")
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$dir/golden.mojo" > "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
diff "$tmp/rust.txt" "$tmp/mojo.txt" | wc -l
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
