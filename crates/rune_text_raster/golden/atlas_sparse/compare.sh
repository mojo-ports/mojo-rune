#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT
cd "$repo_root"
mkdir -p "$temp_dir/upstream" "$temp_dir/reference/src"
git -C "$repo_root/../rune-upstream" archive --format=tar HEAD \
  | tar -xf - -C "$temp_dir/upstream"
sed "s|../../../../../../rune-upstream/crates/rune-text-raster|$temp_dir/upstream/crates/rune-text-raster|" \
  crates/rune_text_raster/golden/atlas_sparse/rust/Cargo.toml \
  > "$temp_dir/reference/Cargo.toml"
cp crates/rune_text_raster/golden/atlas_sparse/rust/Cargo.lock \
  "$temp_dir/reference/Cargo.lock"
cp crates/rune_text_raster/golden/atlas_sparse/rust/src/main.rs \
  "$temp_dir/reference/src/main.rs"
CARGO_TARGET_DIR="$temp_dir/cargo-target" cargo run --offline --quiet \
  --manifest-path "$temp_dir/reference/Cargo.toml" \
  > "$temp_dir/rust.txt"
MODULAR_CACHE_DIR="$temp_dir/mojo-cache" MODULAR_TELEMETRY_ENABLED=0 \
  pixi run mojo run --Werror --fp-mode contract=off -I crates \
  crates/rune_text_raster/golden/atlas_sparse/atlas_sparse_golden.mojo \
  > "$temp_dir/mojo.txt"
diff -u "$temp_dir/rust.txt" "$temp_dir/mojo.txt"
printf 'golden diff 0\n'
