#!/bin/sh
# usage: sh crates/rune_media_av/golden/recorder_container/run.sh
# Rust golden (main.rs, compiling upstream recorder/container.rs and error.rs unmodified) vs Mojo
# golden (recorder_container_golden.mojo). Exit 0 when the two outputs are identical.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo/crates/rune_media_av/golden/recorder_container"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/rs/src"
printf '[package]\nname = "recorder_container_golden"\nversion = "0.0.0"\nedition = "2024"\n[workspace]\n' > "$W/rs/Cargo.toml"
sed "s#@UP@#$repo/upstream/src/crates/rune-media-av/src/recorder#g" "$here/main.rs" > "$W/rs/src/main.rs"
(cd "$W/rs" && cargo build --release -q) || { echo "cargo build failed"; exit 1; }
"$W/rs/target/release/recorder_container_golden" > "$W/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$here/recorder_container_golden.mojo" > "$W/mojo.txt"
cmp "$W/rust.txt" "$W/mojo.txt"
wc -l < "$W/rust.txt"
