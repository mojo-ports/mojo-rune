#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

awk '/^fn merge_pre_segment_clusters\(/ { copy = 1 } copy { print } copy && /^}/ { exit }' \
    upstream/src/crates/rune-font/src/ot/complex/use_shaper/reorder.rs > "$work_dir/source.rs"
USE_PRE_MERGE_SOURCE="$work_dir/source.rs" rustc --edition=2024 -O \
    crates/rune_font/golden/golden_use_pre_merge/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --Werror --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_use_pre_merge/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s large-syllable USE cluster merge cases.\n' \
    "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
