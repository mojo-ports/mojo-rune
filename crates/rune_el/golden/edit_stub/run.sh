#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
dir="$repo/crates/rune_el/golden/edit_stub"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
CARGO_TARGET_DIR="$tmp/target" cargo run --offline --release --quiet \
    --manifest-path "$dir/Cargo.toml" -- "$dir/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_el/golden/edit_stub/golden.mojo \
    crates/rune_el/golden/edit_stub/cases.txt > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
