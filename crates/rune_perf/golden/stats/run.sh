#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ln -s "$repo/upstream/src/crates/rune-perf/src/stats.rs" "$tmp/stats.rs"
cp "$repo/crates/rune_perf/golden/stats/main.rs" "$tmp/main.rs"
rustc --edition=2024 --crate-type=lib --crate-name rune_json \
    "$repo/upstream/src/crates/rune-json/src/lib.rs" -o "$tmp/librune_json.rlib"
rustc --edition=2024 -D warnings --extern rune_json="$tmp/librune_json.rlib" \
    "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" "$repo/crates/rune_perf/golden/stats/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_perf/golden/stats/tt_stats_golden.mojo \
    crates/rune_perf/golden/stats/cases.txt > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
