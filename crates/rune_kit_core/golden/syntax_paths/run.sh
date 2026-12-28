#!/bin/sh
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 -I "$dir/make_inputs.py" > "$tmp/inputs.txt"
rustc --edition=2024 -D warnings --cfg 'feature="syntax"' --crate-type lib --crate-name rune_highlights "$dir/highlights_stub.rs" -o "$tmp/librune_highlights.rlib"
rustc --edition=2024 -D warnings --cfg 'feature="syntax"' --extern rune_highlights="$tmp/librune_highlights.rlib" "$dir/golden_rust.rs" -o "$tmp/ref"
"$tmp/ref" < "$tmp/inputs.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$dir/golden.mojo" < "$tmp/inputs.txt" > "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
diff "$tmp/rust.txt" "$tmp/mojo.txt" | wc -l
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
