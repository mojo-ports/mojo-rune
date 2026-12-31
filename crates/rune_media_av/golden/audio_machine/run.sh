#!/bin/sh
# usage: sh crates/rune_media_av/golden/audio_machine/run.sh
# Rust golden (main.rs) compiles upstream audio/machine.rs, audio/machine/rewind.rs and
# audio/types.rs unmodified (copied into a scratch crate; audio_mod.rs stands in for audio/mod.rs,
# rune_core_stub/ for the rune-core items) and replays a 1200-event trace. The Mojo golden
# (audio_machine_golden.mojo) replays the same trace. Exit 0 when the two outputs are identical.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo/crates/rune_media_av/golden/audio_machine"
up="$repo/upstream/src/crates/rune-media-av/src"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/rs/src/audio/machine"
printf '[package]\nname = "audio_machine_golden"\nversion = "0.0.0"\nedition = "2024"\n\n[dependencies]\nrune-core = { path = "%s/rune_core_stub" }\n\n[workspace]\n' "$here" > "$W/rs/Cargo.toml"
cp "$here/audio_mod.rs" "$W/rs/src/audio/mod.rs"
cp "$up/audio/types.rs" "$up/audio/machine.rs" "$W/rs/src/audio/"
cp "$up/audio/machine/rewind.rs" "$W/rs/src/audio/machine/"
cp "$here/main.rs" "$W/rs/src/main.rs"
(cd "$W/rs" && cargo build --release -q) || { echo "cargo build failed"; exit 1; }
"$W/rs/target/release/audio_machine_golden" > "$W/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$here/audio_machine_golden.mojo" > "$W/mojo.txt"
cmp "$W/rust.txt" "$W/mojo.txt"
wc -l < "$W/rust.txt"
