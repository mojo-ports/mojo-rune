#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/capture"
ln -s "$repo/upstream/src/crates/rune-cli/src/capture/scan.rs" "$tmp/capture/scan.rs"
cp "$repo/crates/rune_cli/golden/capture_scan/driver.rs" "$tmp/capture/driver.rs"
cp "$repo/crates/rune_cli/golden/capture_scan/main.rs" "$tmp/main.rs"
rustc --edition=2024 -D warnings "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" "$repo/crates/rune_cli/golden/capture_scan/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_cli/golden/capture_scan/tt_capture_scan_golden.mojo \
    crates/rune_cli/golden/capture_scan/cases.txt > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
