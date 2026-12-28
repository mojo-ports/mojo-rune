#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
rustc --edition=2024 -D warnings "$repo/crates/rune_text_types/golden/golden_icon_source_identity/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror -I crates \
    crates/rune_text_types/golden/tt_icon_source_identity_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
