#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

python3 crates/rune_font/golden/golden_use_stage/oracle.py "$work_dir"
USE_ORACLE_DIR="$work_dir" rustc --edition=2024 -O -A dead_code     crates/rune_font/golden/golden_use_stage/main.rs -o "$work_dir/rust"
"$work_dir/rust" < "$work_dir/tags.txt" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data"     pixi run mojo build --target-accelerator=none -I crates -I port crates/rune_font/golden/golden_use_stage/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/tags.txt" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched USE routing and feature stages across %s tags.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
