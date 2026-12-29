# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/delta/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Dual-magic bundle-level binary delta engine (`rnpatch-v1` + `ocpatch-v1`).

Deviations:
- The Rust file only declares and re-exports its children. Mojo has no `__init__` files, so this
  file holds only the module doc. Children are imported by path: `rune_update.delta.format`,
  `rune_update.delta.cow`, `rune_update.delta.apply`, `rune_update.delta.diff`.
- `delta/gear.rs` (`feature = "diff"`) is not ported in this step: it needs the `rune_patch`
  Translator/Control/DiffParams API, which is not wired into this crate yet.
- The `format`, `cow`, `apply` and `diff` children are owned by steps 148.6 and 148.7 and are not
  written here.
"""
