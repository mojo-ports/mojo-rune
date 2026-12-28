#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    printf 'usage: %s FONT.ttf\n' "$0" >&2
    exit 2
fi

caller_dir=$PWD
font_path=$1
if [[ "$font_path" != /* ]]; then
    font_path="$caller_dir/$font_path"
fi
if [[ ! -f "$font_path" ]]; then
    printf 'font file not found: %s\n' "$font_path" >&2
    exit 2
fi

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(cd -- "$script_dir/../../../.." && pwd)
rust_manifest="$repo_root/crates/rune_text_raster/golden/outline/rust/Cargo.toml"
mojo_driver="$repo_root/crates/rune_text_raster/golden/outline/build_golden.mojo"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/rune-outline-build-golden.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT
export CARGO_TARGET_DIR="$tmp_dir/cargo-target"

cd "$repo_root"
for section in glyph synth bounded; do
    rust_output="$tmp_dir/rust-$section.txt"
    mojo_output="$tmp_dir/mojo-$section.txt"

    cargo run --locked --offline --quiet --manifest-path "$rust_manifest" -- \
        "$font_path" "$section" >"$rust_output"
    pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
        "$mojo_driver" "$font_path" "$section" >"$mojo_output"

    diff -u "$rust_output" "$mojo_output"
    printf 'outline build %s: exact match\n' "$section"
done
