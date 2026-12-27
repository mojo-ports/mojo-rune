#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT

# Use upstream Hangul stage selectors and import its public feature masks.
awk '
    /^pub\(crate\) fn g(sub|pos)_feature_stage\(/ { copy = 1 }
    copy { print }
    /^}/ { copy = 0 }
' upstream/src/crates/rune-font/src/ot/complex/hangul.rs > "$work_dir/hangul_stage.rs"
python3 - > "$work_dir/tags.txt" <<'PY'
from itertools import product

for chars in product("abcdefghijklmnopqrstuvwxyz ", repeat=4):
    print("".join(chars))
for tag in ("CCMP", "LJMO", "Vjmo", "CALT", "LIGA", "p\tst"):
    print(tag)
PY

HANGUL_STAGE_ORACLE_DIR="$work_dir" CARGO_TARGET_DIR="$work_dir/rust-target" \
    cargo run --locked --offline --quiet --release \
    --manifest-path crates/rune_font/golden/golden_hangul_stage/Cargo.toml \
    < "$work_dir/tags.txt" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    crates/rune_font/golden/golden_hangul_stage/main.mojo -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir/tags.txt" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched Hangul feature stages and masks across %s tags.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
