#!/bin/sh
# Rust reference vs Mojo canvas draw plans for cases.tsv (regenerate with make_cases.py first).
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CARGO_TARGET_DIR="$work/rust-target" cargo run --locked --offline --quiet --release \
    --manifest-path "$here/Cargo.toml" > "$work/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_svg/golden/canvas/main.mojo > "$work/mojo.txt"
diff -u "$work/rust.txt" "$work/mojo.txt"
printf 'Rust and Mojo matched across %s CASE blocks (%s lines).\n' \
    "$(grep -c '^CASE ' "$work/mojo.txt")" "$(wc -l < "$work/mojo.txt" | tr -d ' ')"
