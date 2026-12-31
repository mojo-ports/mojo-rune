#!/bin/sh
# Golden diff for part 72.9: upstream persistent/{mod,codec,disk}.rs (Rust, via rust_driver) against
# persistent/disk.mojo and persistent/mod.mojo, through PersistentCache on one fixed trace.
# Usage: sh crates/rune_image/golden/persistent_disk/run.sh   (from the repo root)
set -e
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
GOLDEN="$ROOT/crates/rune_image/golden/persistent_disk"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

rustc --edition 2024 -O --crate-type lib --crate-name rune_core "$GOLDEN/rust_driver/rune_core_shim/src/lib.rs" -o "$TMP/librune_core.rlib" 2>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
rustc --edition 2024 -O --extern rune_core="$TMP/librune_core.rlib" "$GOLDEN/rust_driver/src/main.rs" -o "$TMP/persistent_disk_rust" 2>>"$TMP/rustc.log" || { cat "$TMP/rustc.log"; exit 1; }
mkdir -p "$TMP/rust_cache"
"$TMP/persistent_disk_rust" "$TMP/rust_cache" > "$TMP/rust.txt"

cd "$ROOT"
mkdir -p "$TMP/mojo_cache"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$GOLDEN/golden_persistent_disk.mojo" "$TMP/mojo_cache" > "$TMP/mojo.txt"

cmp "$TMP/rust.txt" "$TMP/mojo.txt"
echo "golden/persistent_disk: $(wc -l < "$TMP/rust.txt" | tr -d ' ') lines, diff 0"
