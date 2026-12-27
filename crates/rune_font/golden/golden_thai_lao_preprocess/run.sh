#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile the actual upstream Thai/Lao preprocessor and shared mark-sort helpers.
awk '
    /^pub fn modified_combining_class\(/ { single = 1 }
    /^const fn is_sara_am\(/ { copy = 1 }
    /^\/\/\/ Returns .*Thai\/Lao .*GSUB/ { exit }
    copy || single { print }
    /^}/ { single = 0 }
' upstream/src/crates/rune-font/src/ot/complex/thai_lao.rs > "$work_dir/thai_lao_preprocess.rs"
awk '
    /^pub\(crate\) const INSERTION_SORT_LIMIT:/ { print }
    /^pub\(crate\) fn merge_cluster_range\(/ ||
    /^pub\(crate\) fn sort_marks_by_class(_with_merge)?\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/mod.rs >> "$work_dir/thai_lao_preprocess.rs"

THAI_LAO_PREPROCESS_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" \
    RUSTFLAGS="-A dead_code" cargo run --locked --offline --quiet --release \
    --manifest-path crates/rune_font/golden/golden_thai_lao_preprocess/Cargo.toml > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_thai_lao_preprocess/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Thai/Lao preprocessing cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
