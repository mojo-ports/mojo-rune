#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
golden=crates/rune_font/golden/golden_hangul_preprocess

# Compile the actual upstream preprocessing and glyph masks against fixture slots.
awk '
    /^const S_BASE:/ { copy = 1 }
    /^\/\/\/ Returns .*Hangul .*GSUB/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/hangul.rs > "$work_dir/hangul_preprocess.rs"
awk '
    /^pub mod glyph_mask/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/hangul_preprocess.rs"
HANGUL_PREPROCESS_ORACLE_DIR="$work_dir" rustc --edition=2024 -O \
    "$golden/main.rs" -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    "$golden/main.mojo" -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Hangul preprocessing cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
