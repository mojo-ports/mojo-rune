#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo_root/crates/rune_text/golden/shared_types_47_1"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

rustc --edition 2024 -D warnings -o "$tmp/rust" "$here/main.rs"
"$tmp/rust" > "$tmp/rust.txt"
if [ -n "${MOJO_BIN:-}" ]; then
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-text-shared-types-modular-cache" \
        "$MOJO_BIN" run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/shared_types_47_1_golden.mojo" > "$tmp/mojo.txt"
else
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-text-shared-types-modular-cache" \
        pixi run mojo run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/shared_types_47_1_golden.mojo" > "$tmp/mojo.txt"
fi
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
printf 'golden diff 0 (%s lines)\n' "$(wc -l < "$tmp/rust.txt" | tr -d ' ')"
