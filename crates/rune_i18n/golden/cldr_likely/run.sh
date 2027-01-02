#!/bin/sh
# Golden for cldr/{likely,plurals,numbers,lists,fallback,mod}.mojo: Rust (upstream cldr.rs and cldr/*.rs,
# copied unchanged except `rune_core::` is made `crate::rune_core::`) against Mojo.
# Usage: sh crates/rune_i18n/golden/cldr_likely/run.sh   (from the repo root)
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../../.." && pwd)
up="$root/upstream/src/crates/rune-i18n/src"
mkdir -p "$here/rust/src/cldr"
cp "$up/cldr.rs" "$here/rust/src/cldr.rs"
for f in lang_subtags likely lists numbers plurals; do cp "$up/cldr/$f.rs" "$here/rust/src/cldr/$f.rs"; done
sed -i '' -e 's/^use rune_core::/use crate::rune_core::/' -e 's/rune_core::sort::/crate::rune_core::sort::/' \
    "$here/rust/src/cldr.rs" "$here"/rust/src/cldr/*.rs
cd "$here/rust"
cargo run --quiet --release > "$here/rust.txt"
cd "$root"
pixi run mojo run --Werror --fp-mode contract=off -I crates "$here/driver.mojo" > "$here/mojo.txt"
diff "$here/rust.txt" "$here/mojo.txt" && echo "cldr_likely: diff 0 ($(wc -l < "$here/rust.txt") lines)"
