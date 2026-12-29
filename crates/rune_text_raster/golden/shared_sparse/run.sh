#!/bin/sh
# Diffs the Mojo and Rust outputs of the shared sparse golden. Run from the repo root.
# The Rust side compiles the upstream atlas/sparse.rs unchanged (plus backing.rs row helpers and trim.rs ensure_rows).
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
dir=crates/rune_text_raster/golden/shared_sparse
up=$repo/upstream/src/crates/rune-text-raster/src/atlas
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -n '8,14p' "$up/trim.rs" > "$tmp/trim_ensure.rs"
{
    sed -e '/^\/\/!/d' -e '/^mod backing;/d' \
        -e '/^#\[doc(hidden)\] pub use backing::/d' \
        -e 's/^use super::{ATLAS_SIZE, Atlas};/use super::ATLAS_SIZE;/' \
        -e 's/rune_core::sort::small_sort_unstable_by/crate::sort_stub::small_sort_unstable_by/g' \
        "$up/sparse.rs"
    sed -n '386,416p' "$up/sparse/backing.rs"
} > "$tmp/sparse_body.rs"
cp "$repo/$dir/rust/main.rs" "$tmp/main.rs"
rustc --edition 2024 "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$dir/shared_sparse_golden.mojo" > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt" && echo "golden diff 0"
wc -l < "$tmp/rust.txt"
