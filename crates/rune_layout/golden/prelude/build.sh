#!/bin/sh
# usage: build.sh [workdir] -> Rust golden (driver_main.rs) vs Mojo golden (golden.mojo) on the scratch helpers.
# The Rust side builds a copy of the upstream crate in which pub(crate) items are made pub; upstream is not edited.
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
W=${1:-${TMPDIR:-/tmp}/rune_layout_prelude_golden}
mkdir -p "$W/rs/src"
rm -rf "$W/rl" && cp -R "$ROOT/upstream/src/crates/rune-layout" "$W/rl" || exit 1
find "$W/rl/src" -name '*.rs' -exec sed -i '' -e 's/pub(crate)/pub/g' -e 's/^mod scratch;/pub mod scratch;/' -e 's/^mod helpers;/pub mod helpers;/' {} +
sed -i '' -e 's/^edition.workspace = true/edition = "2024"/' -e 's/^license.workspace = true/license = "MIT"/' -e '/^\[lints\]/,$d' "$W/rl/Cargo.toml"
printf '[package]\nname = "pgolden"\nversion = "0.1.0"\nedition = "2024"\n[dependencies]\nrune-layout = { path = "%s" }\n[workspace]\n' "$W/rl" > "$W/rs/Cargo.toml"
cp "$HERE/driver_main.rs" "$W/rs/src/main.rs"
(cd "$W/rs" && cargo build --release -q) || { echo "cargo build failed"; exit 1; }
cd "$ROOT" || exit 1
pixi run mojo build --Werror --fp-mode contract=off -I crates -I port "crates/rune_layout/golden/prelude/golden.mojo" -o "$W/golden" || exit 1
"$W/rs/target/release/pgolden" > "$W/g.out" || exit 1
"$W/golden" > "$W/m.out" || exit 1
echo "rust lines: $(wc -l < "$W/g.out")  mojo lines: $(wc -l < "$W/m.out")"
diff "$W/g.out" "$W/m.out" > "$W/diff.txt"; echo "diff lines: $(wc -l < "$W/diff.txt")"
