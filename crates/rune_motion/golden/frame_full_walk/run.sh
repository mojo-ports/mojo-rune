#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
golden="$repo/crates/rune_motion/golden/frame_full_walk"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cargo run --quiet --release --offline --manifest-path "$golden/rust/Cargo.toml" --target-dir "$tmp/target" > "$tmp/rust.txt"
cmp "$tmp/rust.txt" "$golden/frame_full_walk.expected.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    "$golden/mojo.mojo" > "$tmp/mojo.txt"
cmp "$tmp/mojo.txt" "$golden/frame_full_walk.expected.txt"
wc -l < "$tmp/mojo.txt"
