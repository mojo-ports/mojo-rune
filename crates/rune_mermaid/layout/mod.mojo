# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layered (Sugiyama) graph layout, within-layer ordering, edge routing, connectors,
shared layered scene rendering and monotonic streaming stability.

Only the submodules ported so far are listed here: `grid`. `steady` is on disk but not yet
committed (its owner is still working on it), so it is not listed here yet. `connector`, `draw`,
`layered`, `route`, `fan` and `order` belong to later parts of step 152 and are added to this file
when those parts land.
"""
