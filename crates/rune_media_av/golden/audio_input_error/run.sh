#!/bin/sh
# usage: sh crates/rune_media_av/golden/audio_input_error/run.sh
# Rust golden (src/main.rs) compiles upstream audio/types.rs, audio/buffer.rs, audio/input/error.rs
# and audio/input/ring.rs unmodified (via #[path], so the crate is built from a mirror of the repo
# layout) and prints one line per check. The Mojo golden (audio_input_error_golden.mojo) prints the
# same lines. Exit 0 when the two outputs are identical.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo/crates/rune_media_av/golden/audio_input_error"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/crates/rune_media_av/golden"
cp -R "$here" "$W/crates/rune_media_av/golden/"
ln -s "$repo/upstream" "$W/upstream"
(cd "$W/crates/rune_media_av/golden/audio_input_error" && cargo build --release -q 2>/dev/null) \
  || { echo "cargo build failed"; exit 1; }
"$W/crates/rune_media_av/golden/audio_input_error/target/release/audio_input_error_golden" > "$W/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$here/audio_input_error_golden.mojo" > "$W/mojo.txt"
cmp "$W/rust.txt" "$W/mojo.txt"
wc -l < "$W/rust.txt"
