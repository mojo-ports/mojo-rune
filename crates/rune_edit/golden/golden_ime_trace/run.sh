#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../../" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cargo run --offline --manifest-path "$repo/crates/rune_edit/golden/golden_ime_trace/Cargo.toml" --bin golden-ime-trace > "$tmp/rust.txt"
cargo run --offline --manifest-path "$repo/crates/rune_edit/golden/golden_ime_trace/Cargo.toml" --bin window > "$tmp/rust-window.txt"
cd "$repo"
pixi run mojo run --target-accelerator=none --Werror -I crates \
    crates/rune_edit/golden/ime_trace_golden.mojo > "$tmp/mojo.txt"
pixi run mojo run --target-accelerator=none --Werror -I crates \
    crates/rune_edit/golden/ime_window_golden.mojo > "$tmp/mojo-window.txt"
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
cmp "$tmp/rust-window.txt" "$tmp/mojo-window.txt"
