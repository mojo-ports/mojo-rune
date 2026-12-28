#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
golden="$repo_root/crates/rune_font/golden/golden_aat_morx_type1_geezapro"
font="/System/Library/Fonts/GeezaPro.ttc"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
python3 "$golden/isolate_font.py" "$font" "$work_dir/geeza-type1-only.ttc"
CARGO_TARGET_DIR="$work_dir/rust-target" cargo run --offline --quiet \
    --manifest-path "$golden/Cargo.toml" -- "$work_dir/geeza-type1-only.ttc" \
    > "$work_dir/rust.txt"
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo run --target-accelerator=none --Werror -I crates \
    "$golden/main.mojo" "$work_dir/geeza-type1-only.ttc" > "$work_dir/mojo.txt"
diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
pixi run mojo run --target-accelerator=none --Werror -I crates \
    crates/rune_font/tests/test_aat_morx_type1_geezapro.mojo
printf 'Rust ShapePlan and the direct Mojo type-1 executor matched Geeza Pro subtable 2.\n'
