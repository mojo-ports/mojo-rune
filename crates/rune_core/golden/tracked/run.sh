#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
up="$repo/upstream/src/crates/rune-core/src"
# Build tree: tracked.rs and tracked/slab.rs are upstream files (symlinks); deps.rs is the stub.
mkdir -p "$tmp/tracked"
ln -s "$up/tracked.rs" "$tmp/tracked.rs"
ln -s "$up/tracked/slab.rs" "$tmp/tracked/slab.rs"
cp "$repo/crates/rune_core/golden/tracked/deps_stub.rs" "$tmp/tracked/deps.rs"
cp "$repo/crates/rune_core/golden/tracked/main.rs" "$tmp/main.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_core/golden/tracked/tt_tracked_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
