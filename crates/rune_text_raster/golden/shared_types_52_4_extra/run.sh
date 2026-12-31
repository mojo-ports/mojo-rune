#!/bin/sh
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
rustc --edition 2024 -D warnings "$dir/rust/main.rs" -o "$tmp/ref"
rustc --edition 2024 -D warnings "$dir/records.rs" -o "$tmp/records-ref"
"$tmp/ref" > "$tmp/rust.txt"
"$tmp/records-ref" > "$tmp/records-rust.txt"
if [ -z "${MOJO_BIN:-}" ]; then
    if command -v mojo >/dev/null 2>&1; then
        MOJO_BIN=$(command -v mojo)
    elif [ -x "$repo/.pixi/envs/default/bin/mojo" ]; then
        MOJO_BIN="$repo/.pixi/envs/default/bin/mojo"
    else
        echo "set MOJO_BIN to the project's Mojo 1.3 executable" >&2
        exit 1
    fi
fi
MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"} \
    "$MOJO_BIN" run --Werror --target-accelerator=none --fp-mode contract=off \
    -I "$repo/crates" -I "$repo/port" "$dir/extra.mojo" > "$tmp/mojo.txt"
MODULAR_TELEMETRY_ENABLED=0 MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"} \
    "$MOJO_BIN" run --Werror --target-accelerator=none --fp-mode contract=off \
    -I "$repo/crates" -I "$repo/port" "$dir/records.mojo" > "$tmp/records-mojo.txt"
diff -u "$tmp/rust.txt" "$tmp/mojo.txt"
diff -u "$tmp/records-rust.txt" "$tmp/records-mojo.txt"
echo "golden diff 0; lines: $(wc -l < "$tmp/rust.txt") + $(wc -l < "$tmp/records-rust.txt") records"
