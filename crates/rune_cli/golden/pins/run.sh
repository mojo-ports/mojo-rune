#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src="$repo/upstream/src/crates/rune-cli/src"
mkdir -p "$tmp/pins"
ln -s "$src/pins.rs" "$tmp/pins/mod.rs"
ln -s "$src/pins/entries.rs" "$tmp/pins/entries.rs"
ln -s "$src/pins/lock.rs" "$tmp/pins/lock.rs"
ln -s "$src/git_rev.rs" "$tmp/git_rev.rs"
cp "$repo/crates/rune_cli/golden/pins/main.rs" "$tmp/main.rs"
cp "$repo/crates/rune_cli/golden/pins/driver.rs" "$tmp/driver.rs"
rustc --edition=2024 --crate-type=rlib --crate-name rune_toml -A warnings \
    "$repo/upstream/src/crates/rune-toml/src/lib.rs" -o "$tmp/librune_toml.rlib"
rustc --edition=2024 --crate-type=rlib --crate-name rune_json -A warnings \
    "$repo/upstream/src/crates/rune-json/src/lib.rs" -o "$tmp/librune_json.rlib"
rustc --edition=2024 --crate-type=rlib --crate-name rune_core -A warnings \
    "$repo/crates/rune_cli/golden/pins_lock/rune_core.rs" -o "$tmp/librune_core.rlib"
rustc --edition=2024 -D warnings --extern rune_toml="$tmp/librune_toml.rlib" \
    --extern rune_json="$tmp/librune_json.rlib" --extern rune_core="$tmp/librune_core.rlib" \
    "$tmp/main.rs" -o "$tmp/ref"
"$tmp/ref" "$repo/crates/rune_cli/golden/pins/cases.txt" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror --fp-mode contract=off -I crates \
    crates/rune_cli/golden/pins/tt_pins_golden.mojo \
    crates/rune_cli/golden/pins/cases.txt > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
