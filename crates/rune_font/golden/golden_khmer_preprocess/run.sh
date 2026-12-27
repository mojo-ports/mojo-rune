#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile Rune's actual Khmer preprocessing module up to feature-stage selection.
awk '
    /^#\[derive/ { copy = 1 }
    /^\/\/\/ Returns .*Khmer .*GSUB/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/khmer.rs > "$work_dir/khmer_preprocess.rs"
awk '
    /^pub\(crate\) fn merge_cluster_range\(/ || /^pub mod glyph_mask/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/khmer_preprocess.rs"
awk '/^pub const MAX_SYLLABLE_LEN:/ { print; exit }'     upstream/src/crates/rune-font/src/ot/complex/indic.rs >> "$work_dir/khmer_preprocess.rs"

KHMER_PREPROCESS_ORACLE_DIR="$work_dir" rustc --edition=2024 -O -A dead_code     crates/rune_font/golden/golden_khmer_preprocess/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_khmer_preprocess/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Khmer preprocessing cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
