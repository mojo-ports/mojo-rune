#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the upstream preprocessing helpers against fixture glyph/cmap types.
awk '
    /^pub\(crate\) const POS_BASE_C:/ { print }
    /^const fn (is_matra|is_cons|is_joiner|effective_cat|cat_of)\(/ ||
    /^fn (split_two_part_matras|scan_syllable)\(/ ||
    /^pub\(crate\) fn preprocess\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/indic.rs > "$work_dir/indic_preprocess.rs"
INDIC_PREPROCESS_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" \
    cargo run --locked --offline --quiet --release \
    --manifest-path crates/rune_font/golden/golden_indic_preprocess/Cargo.toml > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_indic_preprocess/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Indic preprocessing cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
