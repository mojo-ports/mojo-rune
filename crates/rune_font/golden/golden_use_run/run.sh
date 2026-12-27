#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --locked --offline --quiet --release \
    --manifest-path crates/rune_font/golden/golden_use_run/Cargo.toml > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_use.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s output lines.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
