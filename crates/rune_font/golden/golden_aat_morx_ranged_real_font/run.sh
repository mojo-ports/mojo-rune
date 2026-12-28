#!/usr/bin/env bash
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
font="${APPLE_CHANCERY_FONT:-/System/Library/Fonts/Supplemental/Apple Chancery.ttf}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
cd "$repo_root"
if [[ ! -f "$font" ]]; then
    echo "Apple Chancery font not found: $font" >&2
    exit 2
fi
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
    --manifest-path crates/rune_font/golden/golden_aat_morx_ranged_real_font/Cargo.toml \
    -- "$font" > "$work_dir/rust.txt"
cmp crates/rune_font/golden/golden_aat_morx_ranged_real_font/apple_chancery_ranged_liga.expected.txt \
    "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_aat_morx_ranged_real_font/mojo.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$font" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched Apple Chancery ranged liga=0 over clusters 0..4.\n'
