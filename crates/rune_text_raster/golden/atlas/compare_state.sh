#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$temp_dir/cargo-target" cargo run --offline --quiet \
  --manifest-path crates/rune_text_raster/golden/atlas/rust/Cargo.toml \
  --bin atlas_state > "$temp_dir/rust.txt"
MODULAR_CACHE_DIR="$temp_dir/mojo-cache" MODULAR_TELEMETRY_ENABLED=0 \
  pixi run mojo build --target-accelerator=none --Werror -I crates \
  -o "$temp_dir/atlas_state_mojo" \
  crates/rune_text_raster/golden/atlas/atlas_state_golden.mojo
"$temp_dir/atlas_state_mojo" > "$temp_dir/mojo.txt"
diff -u "$temp_dir/rust.txt" "$temp_dir/mojo.txt"
