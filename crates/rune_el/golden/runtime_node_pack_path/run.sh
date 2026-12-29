#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
dir="$repo/crates/rune_el/golden/runtime_node_pack_path"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/node_pack"
ln -s "$repo/upstream/src/crates/rune-el/src/runtime/node_pack/path.rs" "$tmp/node_pack/path.rs"
ln -s "$repo/upstream/src/crates/rune-el/src/runtime/node_pack/pool.rs" "$tmp/node_pack/pool.rs"
cp "$dir/node_pack_mod.rs" "$tmp/node_pack/mod.rs"
cp "$dir/main.rs" "$tmp/main.rs"
rustc --edition=2024 --crate-type lib --crate-name procwatch -D warnings "$dir/procwatch_stub.rs" --out-dir "$tmp"
rustc --edition=2024 --crate-type lib --crate-name rune_core -D warnings "$dir/rune_core_stub.rs" --out-dir "$tmp"
rustc --edition=2024 -D warnings -L "$tmp" --extern procwatch --extern rune_core "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" "$dir/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    "$dir/runtime_node_pack_path_golden.mojo" "$dir/cases.txt" > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
