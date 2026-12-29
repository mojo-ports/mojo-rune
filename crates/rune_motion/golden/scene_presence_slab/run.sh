#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
golden="$repo/crates/rune_motion/golden/scene_presence_slab"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
rustc --edition=2024 -D warnings "$golden/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    "$golden/scene_presence_slab_golden.mojo" > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
