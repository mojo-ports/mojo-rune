#!/bin/sh
# Golden check for layout::layered on cluster-free graphs, where along positions decide x (T18).
# Builds the Rust printer against the upstream files, generates the corpus, runs the Mojo driver,
# and compares the two outputs byte for byte. Prints the line count of the Rust output.
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../../.." && pwd)
up="$repo/upstream/src/crates/rune-mermaid/src/layout"
stage=$(mktemp -d "${TMPDIR:-/tmp}/layered_golden.XXXXXX")
trap 'rm -rf "$stage"' EXIT
# layered.rs declares along/loops/ranking next to itself, so stage them in one directory.
ln -s "$up/layered.rs" "$stage/layered.rs"
ln -s "$up/layered/along.rs" "$stage/along.rs"
ln -s "$up/layered/loops.rs" "$stage/loops.rs"
ln -s "$up/layered/ranking.rs" "$stage/ranking.rs"
# The driver also compiles sort.rs, order.rs and curve.rs through #[path]; stage them too.
ln -s "$repo/upstream/src/crates/rune-alloc/src/sort.rs" "$stage/sort.rs"
ln -s "$up/order.rs" "$stage/order.rs"
ln -s "$up/route/curve.rs" "$stage/curve.rs"
sed "s|@STAGE@|$stage|g" "$here/rust_driver_main.rs" > "$stage/main.rs"
rustc -O --edition 2024 -o "$stage/printer" "$stage/main.rs" 2>"$stage/rustc.log" || { cat "$stage/rustc.log"; exit 1; }
python3 -I "$here/gen_graphs.py" "$stage/corpus.txt"
"$stage/printer" "$stage/corpus.txt" > "$stage/rust.out"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$here/driver.mojo" "$stage/corpus.txt" > "$stage/mojo.out"
cmp "$stage/rust.out" "$stage/mojo.out"
echo "golden layout_layered_along: diff 0, $(wc -l < "$stage/rust.out" | tr -d ' ') lines"
