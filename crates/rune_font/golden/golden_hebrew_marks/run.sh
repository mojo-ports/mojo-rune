#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the upstream Hebrew combining-class and reordering helpers.
awk '
    /^const INSERTION_SORT_LIMIT:/ { copy = 1 }
    /^\/\/\/ Returns .*Hebrew .*GSUB/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/hebrew.rs > "$work_dir/hebrew_marks.rs"
HEBREW_MARK_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target"     cargo run --locked --offline --quiet --release     --manifest-path crates/rune_font/golden/golden_hebrew_marks/Cargo.toml > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_hebrew_marks/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Hebrew mark-ordering cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
