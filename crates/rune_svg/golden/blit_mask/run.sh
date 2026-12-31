#!/bin/sh
# Blit mask golden (step 69.11): Rust printer for blit/mask.rs and blit/layer.rs vs the Mojo driver
# (main.mojo). Diff must be empty. The Rust printer includes the upstream files by path (see
# src/main.rs); the svg feature enables the aaa scratch fills that mask.rs calls.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CARGO_TARGET_DIR="$work/rust-target" cargo run --locked --offline --quiet --release --features svg \
    --manifest-path "$here/Cargo.toml" > "$work/rust.txt" 2>/dev/null
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates \
    crates/rune_svg/golden/blit_mask/main.mojo > "$work/mojo.txt" || true
diff -U 1000000000 "$work/rust.txt" "$work/mojo.txt" > "$work/diff.txt" || true
echo "rust lines: $(wc -l < "$work/rust.txt" | tr -d ' ') mojo lines: $(wc -l < "$work/mojo.txt" | tr -d ' ')"
echo "diff lines: $(wc -l < "$work/diff.txt" | tr -d ' ')"
head -20 "$work/diff.txt"
if [ -s "$work/diff.txt" ]; then
    exit 1
fi
