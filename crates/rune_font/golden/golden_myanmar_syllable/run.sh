#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile Rune's actual Myanmar category lookup and syllable scanner.
awk '
    /^#\[derive/ || /^const fn is_cons\(/ { copy = 1 }
    /^const fn cat_of\(/ { copy = 0 }
    /^\/\/\/ Applies canonical combining-class sorting/ { exit }
    /^#\[inline\]/ { next }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/myanmar.rs > "$work_dir/myanmar_syllable.rs"
awk '/^pub const MAX_SYLLABLE_LEN:/ { print; exit }' \
    upstream/src/crates/rune-font/src/ot/complex/indic.rs >> "$work_dir/myanmar_syllable.rs"

MYANMAR_SYLLABLE_ORACLE_DIR="$work_dir" rustc --edition=2024 -O \
    crates/rune_font/golden/golden_myanmar_syllable/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_myanmar_syllable/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Myanmar syllable cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
