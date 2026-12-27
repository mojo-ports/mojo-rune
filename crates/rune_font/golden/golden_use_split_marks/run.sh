#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
golden=crates/rune_font/golden/golden_use_split_marks

# Compile Rune's actual split-mark preparation functions against fixture types.
awk '
    /^fn mapped_mark_split\(/ { copy = 1 }
    /^\/\/\/ Decomposes mapped canonical split marks/ { exit }
    copy { print }
' upstream/src/crates/rune-font/src/ot/complex/use_shaper/mod.rs > "$work_dir/use_split_marks.rs"
USE_SPLIT_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" \
    cargo run --locked --offline --quiet --release \
    --manifest-path "$golden/Cargo.toml" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    "$golden/main.mojo" -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched across %s USE split-mark output lines.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
