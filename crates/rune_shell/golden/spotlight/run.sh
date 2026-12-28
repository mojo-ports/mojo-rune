#!/bin/sh
# Golden check for rune_shell spotlight: builds the upstream spotlight.rs (non-macOS branch) in a
# scratch crate, runs it and the Mojo driver, and diffs the two outputs.
# Usage: sh crates/rune_shell/golden/spotlight/run.sh <scratch-dir>   (run from the repo root)
set -e
ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SCR=${1:?scratch dir}
mkdir -p "$SCR/crate/src"
# The Rust file is compiled with its macOS branches disabled, so the non-macOS behaviour is golden.
sed 's/target_os = "macos"/target_os = "nonexistent"/g' \
  "$ROOT/upstream/src/crates/rune-shell/src/spotlight.rs" > "$SCR/crate/src/spotlight.rs"
cp "$ROOT/crates/rune_shell/golden/spotlight/rust/main.rs" "$SCR/crate/src/main.rs"
cat > "$SCR/crate/src/lib.rs" <<'RS'
#![allow(dead_code, unused)]
pub mod app {
    pub type OnSpotlightOpen = Box<dyn Fn(&str) + Send + Sync>;
    pub fn is_headless() -> bool {
        false
    }
}
pub mod spotlight;
RS
cat > "$SCR/crate/Cargo.toml" <<'TOML'
[package]
name = "spotlight_golden"
version = "0.0.0"
edition = "2024"

[workspace]

[lib]
path = "src/lib.rs"

[[bin]]
name = "spotlight_golden_main"
path = "src/main.rs"
TOML
(cd "$SCR/crate" && cargo run -q --release --bin spotlight_golden_main 2>/dev/null) > "$SCR/rust.txt"
(cd "$ROOT" && pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_shell/golden/spotlight/golden.mojo) > "$SCR/mojo.txt"
diff "$SCR/rust.txt" "$SCR/mojo.txt" && echo "golden diff 0 lines ($(wc -l < "$SCR/mojo.txt") records)"
