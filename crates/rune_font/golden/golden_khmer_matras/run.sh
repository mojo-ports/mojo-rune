#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Compile Rune's actual private helper with fixture glyph slots and cmap.
awk '
    /^const fn is_split_matra\(/ || /^fn split_matras\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/khmer.rs > "$work_dir/khmer_matras.rs"
KHMER_MATRA_ORACLE_DIR="$work_dir" rustc --edition=2024 -O     crates/rune_font/golden/golden_khmer_matras/main.rs -o "$work_dir/rust"
"$work_dir/rust" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_khmer_matras/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s Khmer matra expansion cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
