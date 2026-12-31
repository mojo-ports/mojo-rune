#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$here/../../../.." && pwd)
temp_root=$(mktemp -d)
trap 'rm -rf "$temp_root"' EXIT HUP INT TERM
modular_cache=${MODULAR_CACHE_DIR:-${TMPDIR:-/tmp}/rune-text-layout-cache-tracker-modular-cache}

rustc --edition 2024 -D warnings -o "$temp_root/rust" "$here/main.rs"
"$temp_root/rust" > "$temp_root/rust.txt"
if [ -n "${MOJO_BIN:-}" ]; then
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="$modular_cache" \
        "$MOJO_BIN" run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/layout_cache_tracker_golden.mojo" > "$temp_root/mojo.txt"
else
    (cd "$repo_root" && MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="$modular_cache" \
        pixi run mojo run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/layout_cache_tracker_golden.mojo") > "$temp_root/mojo.txt"
fi

diff -u "$here/expected.txt" "$temp_root/rust.txt"
diff -u "$here/expected.txt" "$temp_root/mojo.txt"
diff -u "$temp_root/rust.txt" "$temp_root/mojo.txt"
printf 'golden diff 0 (%s lines)\n' "$(wc -l < "$temp_root/rust.txt" | tr -d ' ')"
