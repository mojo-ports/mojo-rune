#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --quiet --offline \
    --manifest-path crates/rune_font/golden/golden_deva_pref_diagnostic/Cargo.toml > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_deva_pref_diagnostic/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" > "$work_dir/mojo.txt"
diff -u crates/rune_font/golden/golden_deva_pref_diagnostic/rust.expected "$work_dir/rust.txt"
diff -u crates/rune_font/golden/golden_deva_pref_diagnostic/mojo.expected "$work_dir/mojo.txt"
printf 'Rust and Mojo matched the synthetic Devanagari pref-stage fixture.\n'
