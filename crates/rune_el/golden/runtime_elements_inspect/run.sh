#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
gold="$repo/crates/rune_el/golden/runtime_elements_inspect"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/runtime/elements"
ln -s "$repo/upstream/src/crates/rune-el/src/runtime/elements/inspect.rs" "$tmp/runtime/elements/inspect.rs"
ln -s "$repo/upstream/src/crates/rune-el/src/runtime/elements/text_hit.rs" "$tmp/runtime/elements/text_hit.rs"
cp "$gold/main.rs" "$gold/driver.rs" "$tmp/"
rustc --edition=2024 -D warnings --crate-type=lib --crate-name rune_layout \
    "$gold/rune_layout_stub.rs" -o "$tmp/librune_layout.rlib"
rustc --edition=2024 -D warnings --extern "rune_layout=$tmp/librune_layout.rlib" \
    "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" "$gold/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates \
    crates/rune_el/golden/runtime_elements_inspect/runtime_elements_inspect_golden.mojo \
    crates/rune_el/golden/runtime_elements_inspect/cases.txt > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
