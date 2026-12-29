#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
dir="$repo/crates/rune_el/golden/shared_types_86_50"
src="$repo/upstream/src/crates/rune-el/src"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export MODULAR_TELEMETRY_ENABLED=0
export MODULAR_CACHE_DIR=${MODULAR_CACHE_DIR:-"$tmp/mojo-cache"}
# handlers.rs 60-136: SwipeEdge, Phase, Drag (the `impl Drag` accessors follow and are not needed).
sed -n '60,136p' "$src/el/handlers.rs" > "$tmp/handlers_types.rs"
# pointer.rs 13-58: PointerKind, PointerMetrics; 241-247: PointerTelemetry (its impl is not needed).
{ sed -n '13,58p' "$src/el/handlers/pointer.rs"; sed -n '241,247p' "$src/el/handlers/pointer.rs"; } > "$tmp/pointer_types.rs"
# drag_auto_scroll.rs whole, minus the `//!` module header.
sed -e "/^\/\/!/d" "$src/el/scroll/drag_auto_scroll.rs" > "$tmp/drag_auto_scroll.rs"
HANDLERS_SRC="$tmp/handlers_types.rs" POINTER_SRC="$tmp/pointer_types.rs" DRAG_SRC="$tmp/drag_auto_scroll.rs" \
    rustc --edition=2024 -D warnings "$dir/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    "$dir/shared_types_86_50_golden.mojo" > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
