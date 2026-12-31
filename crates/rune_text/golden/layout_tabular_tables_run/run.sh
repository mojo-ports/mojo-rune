#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo_root/crates/rune_text/golden/layout_tabular_tables_run"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

CARGO_TARGET_DIR="$tmp/cargo-target" cargo run --offline --quiet --manifest-path "$here/rust/Cargo.toml" > "$tmp/rust.txt"
MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="$tmp/modular-cache" \
    pixi run mojo run --target-accelerator=none --Werror -I "$repo_root/crates" \
    "$here/layout_tabular_tables_run_golden.mojo" > "$tmp/mojo.txt"
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
diff -u "$here/expected.txt" "$tmp/mojo.txt"
printf 'golden diff 0 (%s lines)\n' "$(wc -l < "$tmp/rust.txt" | tr -d ' ')"
