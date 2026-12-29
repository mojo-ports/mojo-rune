#!/bin/sh
# Golden check for rune_shell popup placement: builds the upstream popup/placement.rs and
# popup/types.rs (without the outcomes submodule, which is not ported yet) in a scratch crate,
# runs it and the Mojo driver, and diffs the two outputs.
# Usage: sh crates/rune_shell/golden/popup/run.sh <scratch-dir>   (run from the repo root)
set -e
ROOT=$(cd "$(dirname "$0")/../../../.." && pwd)
SCR=${1:?scratch dir}
SRC="$ROOT/upstream/src/crates/rune-shell/src/popup"
mkdir -p "$SCR/crate/src/popup"
# types.rs re-exports the outcome types from popup/types/outcomes.rs; that file belongs to a later
# part, so its module line and re-export are dropped. Placement and the value types are verbatim.
sed -e '/^#\[doc(hidden)\] pub mod outcomes;/d' \
    -e '/^pub use outcomes::{/,/^};/d' \
  "$SRC/types.rs" > "$SCR/crate/src/popup/types.rs"
cp "$SRC/placement.rs" "$SCR/crate/src/popup/placement.rs"
cp "$ROOT/crates/rune_shell/golden/popup/rust/main.rs" "$SCR/crate/src/main.rs"
mkdir -p "$SCR/crate/src/popup/host"
cp "$SRC/host/motion.rs" "$SCR/crate/src/popup/host/motion.rs"
# motion.rs reads crate::time::{Instant, now}; this shim counts 1/8 s ticks so every Instant and
# Duration the driver builds is exact in f64 on both sides.
cat > "$SCR/crate/src/time.rs" <<'RS'
use std::time::Duration;
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Instant(pub u64);
impl Instant {
    pub fn saturating_duration_since(self, earlier: Instant) -> Duration {
        Duration::from_millis(self.0.saturating_sub(earlier.0) * 125)
    }
    pub fn checked_add(self, d: Duration) -> Option<Instant> {
        self.0.checked_add((d.as_millis() / 125) as u64).map(Instant)
    }
}
pub fn now() -> Instant {
    Instant(0)
}
RS
cat > "$SCR/crate/src/lib.rs" <<'RS'
#![allow(dead_code, unused)]
pub mod time;
pub mod popup {
    pub mod types;
    pub mod placement;
    pub mod host {
        pub mod motion;
    }
}
RS
cat > "$SCR/crate/Cargo.toml" <<'TOML'
[package]
name = "popup_golden"
version = "0.0.0"
edition = "2024"

[workspace]

[lib]
path = "src/lib.rs"

[[bin]]
name = "popup_golden_main"
path = "src/main.rs"
TOML
(cd "$SCR/crate" && cargo run -q --release --bin popup_golden_main 2>/dev/null) > "$SCR/rust.txt"
(cd "$ROOT" && pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_shell/golden/popup/golden.mojo) > "$SCR/mojo.txt"
diff "$SCR/rust.txt" "$SCR/mojo.txt" && echo "golden diff 0 lines ($(wc -l < "$SCR/mojo.txt") records)"
