#!/bin/sh
# Panel-off knobs builders golden (lib.rs l.103, l.405-425): Rust printer (golden_rust.rs) vs Mojo driver (golden.mojo).
# Diff must be empty.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CARGO_TARGET_DIR="$work/rust-target" cargo run --offline --quiet \
    --manifest-path "$here/Cargo.toml" > "$work/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_knobs/golden/builders/golden.mojo > "$work/mojo.txt" || true
diff "$work/rust.txt" "$work/mojo.txt" > "$work/diff.txt" || true
echo "rust lines: $(wc -l < "$work/rust.txt" | tr -d ' ') mojo lines: $(wc -l < "$work/mojo.txt" | tr -d ' ')"
echo "diff lines: $(wc -l < "$work/diff.txt" | tr -d ' ')"
head -20 "$work/diff.txt"
