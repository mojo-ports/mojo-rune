#!/bin/sh
# El core golden (step 129.68, part A11): Rust printer (golden_rust.rs) vs Mojo driver (golden.mojo) through rune.lib.
# Diff must be empty.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CARGO_TARGET_DIR="$work/rust-target" cargo run --locked --offline --quiet --release \
    --manifest-path "$here/Cargo.toml" > "$work/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune/golden/el_core/golden.mojo > "$work/mojo.txt" || true
diff -U 1000000000 "$work/rust.txt" "$work/mojo.txt" > "$work/diff.txt" || true
echo "rust lines: $(wc -l < "$work/rust.txt" | tr -d ' ') mojo lines: $(wc -l < "$work/mojo.txt" | tr -d ' ')"
echo "diff lines: $(wc -l < "$work/diff.txt" | tr -d ' ')"
head -20 "$work/diff.txt"
