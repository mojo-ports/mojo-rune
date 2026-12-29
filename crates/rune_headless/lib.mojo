# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Crate surface of rune_headless. Upstream lib.rs is mostly a re-export list over the whole crate,
# plus the Notify/Lens handler aliases (Rc<dyn Fn>, no Mojo 1.3 equivalent) and the Acts/root
# helpers that need the El framework. Part 133.2 ports only grip.mojo and color_picker/ (mod.mojo
# and hsv.mojo); the re-exports of the other modules are added by their own parts.
