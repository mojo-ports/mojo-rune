#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo_root/crates/rune_text/golden/layout_decorations_range"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

rustc --edition 2024 -D warnings -o "$tmp/rust" "$here/main.rs"
"$tmp/rust" > "$tmp/rust.txt"
if [ -n "${MOJO_BIN:-}" ]; then
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-text-layout-decorations-range-modular-cache" \
        "$MOJO_BIN" run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/layout_decorations_range_golden.mojo" > "$tmp/mojo.txt"
else
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-text-layout-decorations-range-modular-cache" \
        pixi run mojo run --Werror -I "$repo_root/crates" \
        "$here/layout_decorations_range_golden.mojo" > "$tmp/mojo.txt"
fi
diff -u "$here/expected.txt" "$tmp/rust.txt"
diff -u "$here/expected.txt" "$tmp/mojo.txt"
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
printf 'golden diff 0 (%s lines)\n' "$(wc -l < "$tmp/rust.txt" | tr -d ' ')"
