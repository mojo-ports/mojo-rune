#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/guard"
for f in lex expr parse; do
    ln -s "$repo/upstream/src/crates/rune-cli/src/guard/$f.rs" "$tmp/guard/$f.rs"
done
cp "$repo/crates/rune_cli/golden/guard_expr/main.rs" "$tmp/main.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" "$repo/crates/rune_cli/golden/guard_expr/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_cli/golden/guard_expr/guard_expr_golden.mojo \
    crates/rune_cli/golden/guard_expr/cases.txt > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
