# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/delta/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Dual-magic bundle-level binary delta engine (`rnpatch-v1` + `ocpatch-v1`).

Deviations:
- The Rust file only declares and re-exports its children. Mojo has no `__init__` files, so this
  file holds only the module doc. Children are imported by path: `rune_update.delta.format`,
  `rune_update.delta.cow`, `rune_update.delta.apply`, `rune_update.delta.diff`, `rune_update.delta.gear`.
- `delta/gear.rs` is ported in `delta/gear.mojo` (Gear-anchor identical-span skip, rune_patch path
  only; the bidiff `fast-diff` feature is not ported). Its golden diff is not yet run.
- The `format`, `cow`, `apply` and `diff` children are owned by steps 148.6 and 148.7 and are not
  written here.
"""
