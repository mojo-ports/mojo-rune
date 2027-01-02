# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime/cx.rs (Env only)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Env`: the view environment an app literal sets (system dark mode and the display scale).
The rest of cx.rs (`Cx`, `CxCore`, `ViewDefaults`) waits on steps 86.4 and 123; only `Env` has no dependencies."""


@fieldwise_init
struct Env(Copyable, ImplicitlyCopyable, Equatable):
    var system_dark: Bool
    var scale: Float32

    @staticmethod
    def default() -> Env:
        """`Env::default()`: dark, scale 1."""
        return Env(True, 1.0)
