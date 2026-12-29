#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dir="$repo/crates/rune_fx/golden/support"
ln -s "$repo/upstream/src/crates/rune-fx/src/support.rs" "$tmp/support.rs"
cp "$dir/main.rs" "$tmp/main.rs"
rustc --edition=2024 --crate-type rlib --crate-name rune_gpu "$dir/rune_gpu_stub.rs" --out-dir "$tmp"
rustc --edition=2024 -D warnings --extern rune_gpu="$tmp/librune_gpu.rlib" "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_fx/golden/support/support_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
