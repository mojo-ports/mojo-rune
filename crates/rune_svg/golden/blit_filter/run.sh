#!/bin/sh
# Blit golden (step 69.17): Rust printer (src/main.rs, rune-svg render_svg_rgba over 13 SVG cases at
# 32 px) vs the Mojo driver (main.mojo). The text must match exactly; the diff must be empty.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CARGO_TARGET_DIR="$work/rust-target" cargo run --locked --offline --quiet --release \
    --manifest-path "$here/Cargo.toml" > "$work/rust.txt" 2>/dev/null
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates \
    crates/rune_svg/golden/blit_filter/main.mojo > "$work/mojo.txt"
diff -U 1000000000 "$work/rust.txt" "$work/mojo.txt" > "$work/diff.txt" || true
echo "rust lines: $(wc -l < "$work/rust.txt" | tr -d ' ') mojo lines: $(wc -l < "$work/mojo.txt" | tr -d ' ')"
echo "diff lines: $(wc -l < "$work/diff.txt" | tr -d ' ')"
head -20 "$work/diff.txt"
if [ -s "$work/diff.txt" ]; then
    exit 1
fi
