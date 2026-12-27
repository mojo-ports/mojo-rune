#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the upstream private helpers against the fixture's cmap implementation.
awk '
    /^fn vowel_decomposition\(/ { copy = 1 }
    /^\/\/\/ Decomposes compound Tibetan vowel signs/ { exit }
    copy
' upstream/src/crates/rune-font/src/ot/complex/tibetan.rs > "$work_dir/mapped_decomposition.rs"
TIBETAN_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_tibetan_vowels/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_tibetan_vowels/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Tibetan vowel mapping cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
