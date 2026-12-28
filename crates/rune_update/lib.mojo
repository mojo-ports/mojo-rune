# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-platform self-updater for Rune applications (crate root).

Deviations:
- The Rust crate root is `cfg`-gated module declarations and re-exports. Mojo has no `__init__`
  files and no crate-level cfg, so this file keeps only the non-module code: `is_desktop_target`.
  Each module is imported by its own path (`from rune_update.model import ...`).
- `is_desktop_target` is `cfg!`-evaluated in Rust. The Mojo port targets macOS arm64 (the only
  platform this port is built for), so it returns True.
Not ported here (module declarations only, owned by other steps): config, crypto, ed25519, fault,
feed, handoff, hooks, json, machine, model (see model.mojo), policy, store, transport, trust, tests.
"""


def is_desktop_target() -> Bool:
    """True on desktop targets where native in-app staging and binary patching are supported."""
    return True
