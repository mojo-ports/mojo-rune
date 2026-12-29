# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-fx/src/layers/fx_ext.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate-local extension-trait registry for FX `Renderer` implementations.

Deviation: the Rust file is only `pub(crate) use` re-exports of the `*FxExt` traits so that no
inherent `impl Renderer` block lives outside core `rune-render`. Mojo 1.3 has no trait objects,
no trait re-export, and no inherent-impl split, so there is no runtime content to port here.
The forwarders are ported as plain functions in their owning modules instead.
"""
