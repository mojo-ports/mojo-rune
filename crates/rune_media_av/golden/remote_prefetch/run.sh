#!/bin/sh
# usage: sh crates/rune_media_av/golden/remote_prefetch/run.sh
# Rust golden (src/main.rs) compiles upstream remote/state.rs unmodified via #[path] and
# replays the reconnect and transport trace. The Mojo golden (remote_prefetch_golden.mojo)
# prints the same lines. Exit 0 when the two outputs are identical and match expected.txt.
# Cargo writes its build output to a temp dir; Cargo.lock is removed after the build.
set -eu
repo=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
here="$repo/crates/rune_media_av/golden/remote_prefetch"
W=$(mktemp -d)
trap 'rm -rf "$W"; rm -f "$here/Cargo.lock"' EXIT
(cd "$here" && CARGO_TARGET_DIR="$W/target" cargo build --release -q) || { echo "cargo build failed"; exit 1; }
"$W/target/release/remote_prefetch_golden" > "$W/rust.txt"
cd "$repo"
pixi run mojo run --Werror --fp-mode contract=off -I crates -I port "$here/remote_prefetch_golden.mojo" > "$W/mojo.txt"
cmp "$W/rust.txt" "$W/mojo.txt"
cmp "$W/mojo.txt" "$here/expected.txt"
wc -l < "$W/mojo.txt"
