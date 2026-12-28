#!/bin/sh
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src="$repo/upstream/src/crates/rune-a11y/src"
sed "s|@REPO@|$repo|g" "$dir/golden_rust.rs" > "$tmp/main.rs"
sed "s|^mod props;|#[path = \"$src/model/props.rs\"] mod props;|" "$src/model.rs" > "$tmp/model.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$dir/golden.mojo" > "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
diff "$tmp/rust.txt" "$tmp/mojo.txt" | wc -l
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
