#!/bin/sh
# Golden check: Rust printer (upstream cfg gates, written as runtime booleans) vs Mojo driver
# output (expect an empty diff). Also checks the host row against the real cfg!() of the printer.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$here/../../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/ref/src"
cp "$here/main.rs" "$tmp/ref/src/main.rs"
cat > "$tmp/ref/Cargo.toml" <<'TOML'
[package]
name = "rune_wayland_lib_golden"
version = "0.0.0"
edition = "2021"

[workspace]
TOML
cargo run -q --offline --manifest-path "$tmp/ref/Cargo.toml" > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_wayland/golden/lib/lib_golden.mojo > "$tmp/mojo.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
echo "lib golden: empty diff ($(wc -l < "$tmp/mojo.txt" | tr -d ' ') lines)"
