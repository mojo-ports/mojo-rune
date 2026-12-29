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
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_aat_morx_ranged_real_font/mojo.mojo -o "$work_dir/mojo"
for case in 0 1 2 3 4 5 6; do
    CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
        --manifest-path crates/rune_font/golden/golden_aat_morx_ranged_real_font/Cargo.toml \
        -- "$font" "$case" > "$work_dir/rust.txt"
    "$work_dir/mojo" "$font" "$case" > "$work_dir/mojo.txt"
    if [[ "$case" == 0 ]]; then
        cmp crates/rune_font/golden/golden_aat_morx_ranged_real_font/apple_chancery_ranged_liga.expected.txt \
            "$work_dir/rust.txt"
    fi
    if ! cmp -s "$work_dir/rust.txt" "$work_dir/mojo.txt"; then
        echo "Rust and Mojo differ on Apple Chancery ranged AAT case $case." >&2
        diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt" || true
        exit 1
    fi
done
printf 'Rust and Mojo matched 7 Apple Chancery ranged AAT cases.\n'
