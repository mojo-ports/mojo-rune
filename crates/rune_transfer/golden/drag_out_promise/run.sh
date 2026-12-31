#!/bin/sh
set -eu

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$here/../../../../" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

cd "$repo_root"
CARGO_TARGET_DIR="$tmp/cargo-target" cargo run --offline --quiet \
    --manifest-path "$here/rust/Cargo.toml" > "$tmp/rust.txt"
if [ -n "${MOJO_BIN:-}" ]; then
    MODULAR_TELEMETRY_ENABLED=0 \
    MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-transfer-promise-modular-cache" \
        "$MOJO_BIN" run --target-accelerator=none --Werror -I crates \
        "$here/golden_mojo.mojo" > "$tmp/mojo.txt"
else
    MODULAR_TELEMETRY_ENABLED=0 \
    MODULAR_CACHE_DIR="${TMPDIR:-/tmp}/rune-transfer-promise-modular-cache" \
        pixi run mojo run --target-accelerator=none --Werror -I crates \
        "$here/golden_mojo.mojo" > "$tmp/mojo.txt"
fi
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
lines=$(wc -l < "$tmp/rust.txt" | tr -d ' ')
printf 'golden diff 0 (%s lines)\n' "$lines"
