#!/bin/sh
# Golden for cldr/types.mojo: Rust (upstream cldr.rs, parse and print) against Mojo.
# Usage: sh crates/rune_i18n/golden/cldr_types/run.sh   (from the repo root)
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
src="$root/upstream/src/crates/rune-i18n/src/cldr.rs"
gen="$here/rust/src/cldr_src.rs"
# Cut the module declarations, the Resolved table (needs plurals, numbers, lists) and the tests.
sed -e '/^mod [a-z_]*;$/d' \
    -e '/^\/\/!/d' -e '/^#!\[/d' \
    -e '/^\/\/\/ Compact pre-resolved/,/^\/\/\/ Binary searches/{/^\/\/\/ Binary searches/!d;}' \
    -e 's/^fn parse_bcp47/pub(crate) fn parse_bcp47/' \
    -e '/^#\[cfg(test)\]/,$d' "$src" > "$gen"
cd "$here/rust"
cargo run --quiet > "$here/rust.txt"
cd "$root"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$here/driver.mojo" > "$here/mojo.txt"
diff "$here/rust.txt" "$here/mojo.txt" && echo "cldr_types: diff 0 ($(wc -l < "$here/rust.txt") lines)"
