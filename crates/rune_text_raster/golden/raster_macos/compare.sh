#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
temp_dir="$(mktemp -d)"
trap 'rm -rf "$temp_dir"' EXIT
cd "$repo_root"
mkdir -p "$temp_dir/upstream" "$temp_dir/reference/src"
git -C "$repo_root/../rune-upstream" archive --format=tar HEAD \
  | tar -xf - -C "$temp_dir/upstream"
sed -e "s|../../../../../../rune-upstream/crates/rune-text-raster|$temp_dir/upstream/crates/rune-text-raster|" \
  -e "s|../../../../../../rune-upstream/crates/rune-core|$temp_dir/upstream/crates/rune-core|" \
  -e "s|../../../../../../rune-upstream/crates/rune-font|$temp_dir/upstream/crates/rune-font|" \
  crates/rune_text_raster/golden/raster_macos/rust/Cargo.toml \
  > "$temp_dir/reference/Cargo.toml"
cp crates/rune_text_raster/golden/atlas_sparse/rust/Cargo.lock \
  "$temp_dir/reference/Cargo.lock"
cp crates/rune_text_raster/golden/raster_macos/rust/src/main.rs \
  "$temp_dir/reference/src/main.rs"
RUNE_GOLDEN_FONT="$temp_dir/upstream/crates/rune-text-fonts/assets/Inter-Regular.ttf" \
RUSTFLAGS=-Awarnings CARGO_TARGET_DIR="$temp_dir/cargo-target" cargo run --offline --quiet \
  --manifest-path "$temp_dir/reference/Cargo.toml" \
  > "$temp_dir/rust.txt"
RUNE_GOLDEN_FONT="$temp_dir/upstream/crates/rune-text-fonts/assets/Inter-Regular.ttf" \
MODULAR_CACHE_DIR="$temp_dir/mojo-cache" MODULAR_TELEMETRY_ENABLED=0 \
  MODULAR_CRASH_REPORTING_ENABLED=0 pixi run mojo run --Werror --fp-mode contract=off -I crates \
  crates/rune_text_raster/golden/raster_macos/raster_macos_golden.mojo \
  > "$temp_dir/mojo.txt"
diff -u "$temp_dir/rust.txt" "$temp_dir/mojo.txt"
printf 'golden diff 0\n'
