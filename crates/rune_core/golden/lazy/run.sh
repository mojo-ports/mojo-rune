#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MODULAR_TELEMETRY_ENABLED=0
export MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"}
mojo_bin=${MOJO_BIN:-}
if [ -z "$mojo_bin" ] && [ -x "$repo/.pixi/envs/default/bin/mojo" ]; then
    mojo_bin="$repo/.pixi/envs/default/bin/mojo"
fi
if [ -z "$mojo_bin" ]; then
    echo "set MOJO_BIN or install the project Pixi environment" >&2
    exit 1
fi
cp "$repo/upstream/src/crates/rune-core/src/lazy.rs" "$tmp/lazy.rs"
cp "$repo/upstream/src/crates/rune-core/src/lazy/raw.rs" "$tmp/raw.rs"
cp "$repo/upstream/src/crates/rune-core/src/lazy/types.rs" "$tmp/types.rs"
cp "$repo/upstream/src/crates/rune-core/src/machine.rs" "$tmp/machine.rs"
cp "$repo/crates/rune_core/golden/lazy/main.rs" "$tmp/main.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
"$mojo_bin" run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_core/golden/lazy/lazy_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
