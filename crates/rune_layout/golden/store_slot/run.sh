#!/bin/sh
# usage: sh crates/rune_layout/golden/store_slot/run.sh
# Rust golden (main.rs, built against a copy of upstream rune-layout with pub(crate)/pub(super)
# items made pub; upstream is not edited) vs Mojo golden (store_slot_golden.mojo) over cases.txt.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo/crates/rune_layout/golden/store_slot"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cp -R "$repo/upstream/src/crates/rune-layout" "$W/rl"
find "$W/rl/src" -name '*.rs' -exec sed -i '' -e 's/pub(crate)/pub/g' -e 's/pub(super)/pub/g' {} +
sed -i '' -e 's/^mod store;/pub mod store;/' -e 's/^mod style;/pub mod style;/' "$W/rl/src/lib.rs"
sed -i '' -e 's/^mod slot;/pub mod slot;/' "$W/rl/src/store/mod.rs"
sed -i '' -e 's/^fn ceil_quarter_octave/pub fn ceil_quarter_octave/' "$W/rl/src/store/slot.rs"
sed -i '' -e 's/^edition.workspace = true/edition = "2024"/' -e 's/^license.workspace = true/license = "MIT"/' -e '/^\[lints\]/,$d' "$W/rl/Cargo.toml"
mkdir -p "$W/rs/src"
printf '[package]\nname = "store_slot_golden"\nversion = "0.1.0"\nedition = "2024"\n[dependencies]\nrune-layout = { path = "%s" }\n[workspace]\n' "$W/rl" > "$W/rs/Cargo.toml"
cp "$here/main.rs" "$W/rs/src/main.rs"
(cd "$W/rs" && cargo build --release -q) || { echo "cargo build failed"; exit 1; }
"$W/rs/target/release/store_slot_golden" "$here/cases.txt" > "$W/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$here/store_slot_golden.mojo" "$here/cases.txt" > "$W/mojo.txt"
cmp "$W/rust.txt" "$W/mojo.txt"
wc -l < "$W/rust.txt"
