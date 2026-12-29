# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native macOS out-of-window floating GPU popup backend (NSPanel + Metal CAMetalLayer) for
the popup host.

Deviations: upstream only declares the submodules `backend`, `geometry`, `input`, `lifecycle`,
`panel` and `surface` and re-exports `MacPopupBackend`. Those submodules belong to other parts
and are not in the tree yet, so nothing is declared or re-exported here. Each one is added to
this file when its part lands.
"""
