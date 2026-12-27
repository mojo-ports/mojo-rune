#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../../../.."
work_dir=$(mktemp -d)
trap 'rm -rf "$work_dir"' EXIT
golden=crates/rune_font/golden/golden_use_preprocess

# Use the actual upstream font crate and expose its private preprocessing helper
# through a bridge in the temporary copy.
for crate in rune-font rune-alloc rune-unicode; do
    mkdir "$work_dir/$crate"
    cp -R "upstream/src/crates/$crate/src" "$work_dir/$crate/"
    cp "upstream/src/crates/$crate/Cargo.toml" "$work_dir/$crate/"
done
cat > "$work_dir/Cargo.toml" <<'TOML'
[workspace]
members = ["rune-font", "rune-alloc", "rune-unicode"]
resolver = "3"

[workspace.package]
edition = "2024"
license = "MIT"

[workspace.dependencies]
rune-alloc = { path = "rune-alloc" }
rune-unicode = { path = "rune-unicode", default-features = false }

[workspace.lints]
TOML
awk '!/^rune-deflate = /' "$work_dir/rune-font/Cargo.toml" > "$work_dir/font.toml"
mv "$work_dir/font.toml" "$work_dir/rune-font/Cargo.toml"
sed 's/^mod context;/pub(crate) mod context;/' "$work_dir/rune-font/src/ot/mod.rs" > "$work_dir/ot.rs"
mv "$work_dir/ot.rs" "$work_dir/rune-font/src/ot/mod.rs"
cat "$golden/bridge.rs" >> "$work_dir/rune-font/src/lib.rs"
mkdir -p "$work_dir/rune-font/src/bin"
cp "$golden/src/main.rs" "$work_dir/rune-font/src/bin/use_preprocess_golden.rs"

python3 "$golden/fixtures.py" "$work_dir"
cargo run --offline --quiet --release --manifest-path "$work_dir/Cargo.toml" \
    -p rune-font --no-default-features --bin use_preprocess_golden -- "$work_dir" > "$work_dir/rust.txt"

MODULAR_CACHE_DIR="$work_dir/mojo-cache" XDG_DATA_HOME="$work_dir/mojo-data" \
    pixi run mojo build --target-accelerator=none -I crates -I port \
    "$golden/main.mojo" -o "$work_dir/mojo"
"$work_dir/mojo" "$work_dir" > "$work_dir/mojo.txt"

diff -u "$work_dir/rust.txt" "$work_dir/mojo.txt"
printf 'Rust and Mojo matched USE preprocessing across %s cases.\n' "$(wc -l < "$work_dir/mojo.txt" | tr -d ' ')"
