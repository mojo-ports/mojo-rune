#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
sed -n '/^\/\/\/ USE syllable classification/,$p' \
    upstream/src/crates/rune-font/src/ot/complex/use_shaper/syllable.rs > "$work_dir/syllable.rs"
USE_SYLLABLE_SOURCE="$work_dir/syllable.rs" rustc --edition=2024 -A dead_code -A non_snake_case -O \
    crates/rune_font/golden/golden_use_syllable/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --Werror --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_use_syllable/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s USE syllable cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
