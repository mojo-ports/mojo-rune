#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
golden=crates/rune_font/golden/golden_bitmap
upstream=upstream/src/crates
emoji="/System/Library/Fonts/Apple Color Emoji.ttc"

# Build a standalone copy of upstream rune-font (with its two path dependencies) as the oracle.
mkdir -p "$work_dir/rune-font/src/bin" "$work_dir/rune-alloc" "$work_dir/rune-unicode"
cp -R "$upstream/rune-font/src/." "$work_dir/rune-font/src/"
cp -R "$upstream/rune-alloc/src" "$work_dir/rune-alloc/src"
cp -R "$upstream/rune-unicode/src" "$work_dir/rune-unicode/src"
for crate in rune-alloc rune-unicode; do
    sed -e 's/edition.workspace = true/edition = "2024"/' \
        -e '/license.workspace = true/d' \
        -e '/^\[lints\]/,$d' "$upstream/$crate/Cargo.toml" > "$work_dir/$crate/Cargo.toml"
done
cat > "$work_dir/rune-font/Cargo.toml" <<'TOML'
[package]
name = "rune-font"
version = "0.1.0"
edition = "2024"

[features]
default = ["autohint", "tt-hinting", "aat"]
autohint = []
tt-hinting = []
aat = []

[dependencies]
rune-alloc = { path = "../rune-alloc" }
rune-unicode = { path = "../rune-unicode" }

[lib]
path = "src/lib.rs"
TOML
cp "$golden/main.rs" "$work_dir/rune-font/src/bin/bitmap_oracle.rs"
cargo build --release --quiet --manifest-path "$work_dir/rune-font/Cargo.toml" \
    --target-dir "$work_dir/target" --bin bitmap_oracle

# The oracle writes the synthetic fixtures (f*.bin) and cases.txt into $work_dir.
"$work_dir/target/release/bitmap_oracle" "$work_dir" "$emoji" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    "$golden/main.mojo" -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s bitmap lookups.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
