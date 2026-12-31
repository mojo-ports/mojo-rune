#!/bin/sh
# Compile-images golden (step 68.2): Rust printer vs Mojo compile plans over cases.tsv (regenerate with make_cases.py).
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
CARGO_TARGET_DIR="$work/rust-target" cargo run --locked --offline --quiet --release \
    --manifest-path "$here/Cargo.toml" > "$work/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates \
    crates/rune_svg/golden/compile_images/main.mojo > "$work/mojo.txt" || true
diff -U 1000000000 "$work/rust.txt" "$work/mojo.txt" > "$work/diff.txt" || true
echo "CASE blocks: rust=$(grep -c '^CASE ' "$work/rust.txt") mojo=$(grep -c '^CASE ' "$work/mojo.txt")"
echo "differing cases:"
awk '/^[ +-]CASE /{c=$2} /^[+-][^+-]/{print c}' "$work/diff.txt" | sort | uniq -c
echo "diff lines: $(wc -l < "$work/diff.txt" | tr -d ' ')"
