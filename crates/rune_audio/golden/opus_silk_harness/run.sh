#!/bin/sh
# Golden check for the SILK harness (U1). Builds the Rust printer (golden_rust_state.rs, via
# build_rust.py), runs it, runs silk_rand_state.mojo, and compares the two outputs byte for byte.
# Prints the golden line count, then the diff line count (0 means a match).
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 "$dir/build_rust.py" "$tmp/build"
"$tmp/build/silk_rust" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/silk_rand_state.mojo" > "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
diff "$tmp/rust.txt" "$tmp/mojo.txt" | wc -l
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
