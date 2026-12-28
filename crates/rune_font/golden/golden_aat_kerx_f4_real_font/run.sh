#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 3 ]]; then
    echo "usage: $0 FONT_PATH SCRIPT_TAG TEXT [TEXT ...]" >&2
    exit 2
fi

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
    --manifest-path crates/rune_font/golden/golden_aat_kerx_f4_real_font/Cargo.toml \
    -- "$@" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none --Werror -I crates \
    crates/rune_font/golden/golden_aat_kerx_f4_real_font/mojo.mojo \
    -o "$work_dir/mojo"
"$work_dir/mojo" "$@" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo ShapePlan outputs matched for %q (face 0, script %s, %s samples).\n' "$1" "$2" "$(( $# - 2 ))"
cat "$work_dir/rust.txt"
