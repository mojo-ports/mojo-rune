#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$here/../../../.." && pwd)
temp_root=$(mktemp -d)
trap 'rm -rf "$temp_root"' EXIT HUP INT TERM
target_dir=${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/rune-text-layout-tabular-golden-target}
modular_cache=${MODULAR_CACHE_DIR:-${TMPDIR:-/tmp}/rune-text-layout-tabular-modular-cache}

CARGO_TARGET_DIR="$target_dir" \
    cargo run --offline --quiet --manifest-path "$here/rust/Cargo.toml" > "$temp_root/rust.txt"
if [ -n "${MOJO_BIN:-}" ]; then
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="$modular_cache" \
        "$MOJO_BIN" run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/layout_tabular_golden.mojo" > "$temp_root/mojo.txt"
else
    MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="$modular_cache" \
        pixi run mojo run --target-accelerator=none --Werror -I "$repo_root/crates" \
        "$here/layout_tabular_golden.mojo" > "$temp_root/mojo.txt"
fi

diff -u "$here/expected.txt" "$temp_root/rust.txt"
diff -u "$here/expected.txt" "$temp_root/mojo.txt"
diff -u "$temp_root/rust.txt" "$temp_root/mojo.txt"
sh "$here/cache/run.sh"
