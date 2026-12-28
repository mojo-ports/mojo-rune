#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
cargo run --quiet --offline --manifest-path crates/rune_font/golden/golden_use_bengali_shape/Cargo.toml > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --Werror --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_use_bengali_shape/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo ShapePlan matched across %s Bengali glyphs.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
