#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$here/../../../../" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

cd "$repo_root"
CARGO_TARGET_DIR="$tmp/cargo-target" cargo run --offline --quiet \
    --manifest-path "$here/rust/Cargo.toml" > "$tmp/rust.txt"
MODULAR_TELEMETRY_ENABLED=0 \
MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-transfer-uti-modular-cache" \
    pixi run mojo run --target-accelerator=none --Werror -I crates \
    "$here/golden_mojo.mojo" > "$tmp/mojo.txt"
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
lines=$(wc -l < "$tmp/rust.txt" | tr -d ' ')
printf 'golden diff 0 (%s lines)\n' "$lines"
