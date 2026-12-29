#!/bin/sh
# Golden check for rune_mermaid canvas::measure (builder.rs lines 1-135, native branch).
# Builds the Rust printer against the upstream builder slice, code.rs, model.rs and the shim's
# text.rs, generates the corpus, runs the Mojo driver, and compares the outputs byte for byte.
# Prints the line count of the Rust output.
set -e
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../../../.." && pwd)
stage=$(mktemp -d "${TMPDIR:-/tmp}/canvas_measure_golden.XXXXXX")
trap 'rm -rf "$stage"' EXIT
up="$repo/upstream/src/crates/rune-mermaid/src/canvas"
# builder.rs lines 1-135 are everything before the `over_color` helper (the rest is not measure).
sed '/^\/\/\/ Straight-alpha/,$d' "$up/builder.rs" > "$stage/builder.rs"
sed "s|@REPO@|$repo|g" "$here/rune_stub.rs" > "$stage/rune.rs"
sed "s|@REPO@|$repo|g; s|@STAGE@|$stage|g" "$here/main.rs" > "$stage/main.rs"
rustc --edition 2024 --crate-type lib --crate-name rune -o "$stage/librune.rlib" "$stage/rune.rs" 2>"$stage/rustc_lib.log" || { cat "$stage/rustc_lib.log"; exit 1; }
rustc --edition 2024 --extern "rune=$stage/librune.rlib" -o "$stage/printer" "$stage/main.rs" 2>"$stage/rustc.log" || { cat "$stage/rustc.log"; exit 1; }
python3 -I "$here/gen_cases.py" "$stage/cases.txt"
"$stage/printer" < "$stage/cases.txt" > "$stage/rust.out"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$here/driver.mojo" "$stage/cases.txt" > "$stage/mojo.out"
cmp "$stage/rust.out" "$stage/mojo.out"
echo "golden canvas_measure: diff 0, $(wc -l < "$stage/rust.out" | tr -d ' ') lines"
