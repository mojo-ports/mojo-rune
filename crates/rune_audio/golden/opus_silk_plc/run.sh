#!/bin/sh
# Golden check for SILK PLC, pulses, stereo and decode. Builds the Rust printer (golden_rust_plc.rs)
# with the SILK harness builder, runs it, runs silk_plc.mojo, and compares the sections after the
# `== opus_silk_plc` marker byte for byte. Prints the golden line count, then the diff line count
# (0 means a match).
set -eu
dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo=$(CDPATH= cd -- "$dir/../../../.." && pwd)
harness="$repo/crates/rune_audio/golden/opus_silk_harness"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 "$harness/build_rust.py" "$tmp/build" "$dir/golden_rust_plc.rs"
"$tmp/build/silk_rust" | sed -n '/^== opus_silk_plc$/,$p' > "$tmp/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port -I "$harness" "$dir/silk_plc.mojo" \
  | sed -n '/^== opus_silk_plc$/,$p' > "$tmp/mojo.txt"
wc -l < "$tmp/rust.txt"
diff "$tmp/rust.txt" "$tmp/mojo.txt" | wc -l
cmp "$tmp/rust.txt" "$tmp/mojo.txt"
