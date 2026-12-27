#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the upstream decomposition and cluster merge against fixture types.
awk '
    /^const fn is_above_base_mark\(/ || /^fn sara_am_parts\(/ || /^fn decompose_sara_am\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/thai_lao.rs > "$work_dir/sara_am.rs"
awk '
    /^pub\(crate\) fn merge_cluster_range\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/sara_am.rs"

SARA_AM_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_sara_am/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_sara_am/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s SARA AM decomposition cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
