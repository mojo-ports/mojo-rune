#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$here/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

rustc --edition 2024 -D warnings -o "$tmp/rust" "$here/rust/main.rs"
"$tmp/rust" > "$tmp/rust.txt"
MODULAR_TELEMETRY_ENABLED=0 \
    MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-text-layout-letter-spacing-modular-cache" \
    pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off \
    -I "$repo_root/crates" "$here/layout_shape_styles_letter_spacing_golden.mojo" > "$tmp/mojo.txt"
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
printf 'golden diff 0 (%s generated records)\n' "$(wc -l < "$tmp/rust.txt" | tr -d ' ')"
