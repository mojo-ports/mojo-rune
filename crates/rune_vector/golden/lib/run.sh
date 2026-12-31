#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
mojo=${MOJO_BIN:-"$repo/.pixi/envs/default/bin/mojo"}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

CARGO_TARGET_DIR="$tmp/cargo-target" cargo run --offline --release --quiet \
    --manifest-path "$here/rust/Cargo.toml" > "$tmp/rust.txt"
MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR="$tmp/modular-cache" \
    "$mojo" run --target-accelerator=none --Werror \
    --fp-mode contract=off -I "$repo/crates" -I "$repo/port" \
    "$here/lib_golden.mojo" > "$tmp/mojo.txt"
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
printf 'lib golden: empty diff (%s lines)\n' "$(wc -l < "$tmp/mojo.txt" | tr -d ' ')"
