# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/extensions/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Audited X11 extensions: `randr`, `xinput`, `xkb` and `misc` (XFIXES, SYNC, SHAPE, MIT-SHM,
RENDER, DRI3). Import the modules directly (`from rune_x11.extensions.randr import ...`); Mojo has
no `pub use` re-exports, so this file only holds the header."""
