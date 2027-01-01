#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$temp_dir/cargo-target" cargo run --offline --quiet --bin rune-text-raster-atlas-place-golden --manifest-path crates/rune_text_raster/golden/atlas/rust/Cargo.toml \
  > "$temp_dir/rust.txt"
pixi run mojo build --target-accelerator=none --Werror -I crates \
  -o "$temp_dir/place_mojo" \
  crates/rune_text_raster/golden/atlas/place_golden.mojo
"$temp_dir/place_mojo" > "$temp_dir/mojo.txt"
diff -u "$temp_dir/rust.txt" "$temp_dir/mojo.txt"
