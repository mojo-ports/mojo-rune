#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/app"
ln -s "$repo/upstream/src/crates/rune-host/src/app/flags.rs" "$tmp/app/flags.rs"
cp "$repo/crates/rune_host/golden/app_chrome_spec/main.rs" "$tmp/main.rs"
rustc --edition=2021 -D warnings --cfg 'feature="devtools"' "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_host/golden/app_chrome_spec/flags_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
