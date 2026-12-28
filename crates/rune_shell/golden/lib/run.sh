#!/bin/sh
# Golden check for rune_shell lib: builds upstream login_item.rs, message_dialog.rs and the
# encode_outside_host fn of open_url.rs (non-macOS branches) in a scratch crate, runs it and the
# Mojo driver, and diffs the two outputs.
# Usage: sh crates/rune_shell/golden/lib/run.sh <scratch-dir>   (run from the repo root)
set -e
ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SCR=${1:?scratch dir}
SRC="$ROOT/upstream/src/crates/rune-shell/src"
mkdir -p "$SCR/crate/src"
# The Rust files are compiled with their macOS branches disabled, so the non-macOS behaviour is golden.
sed -e 's/target_os = "macos"/target_os = "nonexistent"/g' \
    -e 's/rune_core::env::var/crate::env_stub::var/g' \
  "$SRC/login_item.rs" > "$SCR/crate/src/login_item.rs"
# combined_body is cfg'd to windows/linux upstream; it is pure, so it is compiled here as well.
sed -e 's/target_os = "macos"/target_os = "nonexistent"/g' \
    -e 's/#\[cfg(any(test, feature = "test-hooks", target_os = "windows", target_os = "linux"))\]/#[cfg(all())]/' \
  "$SRC/message_dialog.rs" > "$SCR/crate/src/message_dialog.rs"
# encode_outside_host from open_url.rs (the rest of open_url.rs needs rune_el and is not ported).
{
  echo "#![allow(dead_code, unused)]"
  awk '/pub fn encode_outside_host/{p=1} p{print} p && /^}/{exit}' "$SRC/open_url.rs" \
    | sed 's/^#\[doc(hidden)\] //'
} > "$SCR/crate/src/open_url_encode.rs"
cp "$ROOT/crates/rune_shell/golden/lib/rust/main.rs" "$SCR/crate/src/main.rs"
cat > "$SCR/crate/src/lib.rs" <<'RS'
#![allow(dead_code, unused)]
pub mod app {
    pub fn app_id() -> Option<&'static str> {
        None
    }
    pub fn headless_run() -> Option<String> {
        None
    }
    pub fn is_headless() -> bool {
        std::env::var("GOLDEN_HEADLESS").is_ok()
    }
}
pub mod credentials {
    pub fn headless_runtime_noted() -> bool {
        false
    }
}
pub mod compose {
    pub fn offscreen_dialogs_suppressed() -> bool {
        false
    }
}
pub mod env_stub {
    pub fn var(name: &str) -> Option<String> {
        std::env::var(name).ok()
    }
}
pub mod login_item;
pub mod message_dialog;
pub mod open_url_encode;
RS
cat > "$SCR/crate/Cargo.toml" <<'TOML'
[package]
name = "lib_golden"
version = "0.0.0"
edition = "2024"

[workspace]

[lib]
path = "src/lib.rs"

[[bin]]
name = "lib_golden_main"
path = "src/main.rs"
TOML
(cd "$SCR/crate" && cargo run -q --release --bin lib_golden_main 2>/dev/null) > "$SCR/rust.txt"
(cd "$ROOT" && pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_shell/golden/lib/golden.mojo) > "$SCR/mojo.txt"
diff "$SCR/rust.txt" "$SCR/mojo.txt" && echo "golden diff 0 lines ($(wc -l < "$SCR/mojo.txt") records)"
