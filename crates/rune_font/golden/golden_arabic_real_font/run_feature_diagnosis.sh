#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/../../../.." && pwd)"
golden="$repo_root/crates/rune_font/golden/golden_arabic_real_font"
font="/System/Library/Fonts/GeezaPro.ttc"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

cd "$repo_root"
CARGO_TARGET_DIR="$work_dir/rust-target" cargo build --offline --quiet \
    --manifest-path "$golden/Cargo.toml" --bin feature_probe
MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates "$golden/probe.mojo" \
    -o "$work_dir/mojo-probe"
python3 "$golden/diagnose_morx.py" "$font" \
    "$work_dir/rust-target/debug/feature_probe" "$work_dir/mojo-probe" \
    "$work_dir/isolated" 'طريق'
