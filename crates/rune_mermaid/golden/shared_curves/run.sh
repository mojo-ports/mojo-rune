#!/bin/sh
# Golden check for rune_mermaid.shared.curves (ellipse and rounded_rect from canvas/curves.rs).
# Builds the Rust printer against the upstream files, generates 3500 cases, runs the Mojo driver,
# and compares the two outputs byte for byte. Prints the line count of the Rust output.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/shared_curves_golden.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
sed "s|@REPO@|$repo|g" "$here/rust_driver_main.rs" > "$tmp/main.rs"
shim="$repo/upstream/src/tools/mermaid-wasm/rune-shim/src/lib.rs"
rustc --edition=2024 --crate-type=rlib --crate-name=mermaid_rune_shim -o "$tmp/libmermaid_rune_shim.rlib" "$shim" 2>"$tmp/rustc.log" || { cat "$tmp/rustc.log"; exit 1; }
rustc --edition=2024 --extern "rune=$tmp/libmermaid_rune_shim.rlib" -o "$tmp/printer" "$tmp/main.rs" 2>"$tmp/rustc.log" || { cat "$tmp/rustc.log"; exit 1; }
python3 -I "$here/gen_cases.py" "$tmp/cases.txt"
"$tmp/printer" "$tmp/cases.txt" > "$tmp/rust.out"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates -I port \
    "$here/driver.mojo" "$tmp/cases.txt" > "$tmp/mojo.out"
cmp "$tmp/rust.out" "$tmp/mojo.out"
echo "golden shared_curves: diff 0, $(wc -l < "$tmp/rust.out" | tr -d ' ') lines"
