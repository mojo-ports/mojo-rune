# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/hint/mod.rs (HintMode, moved here)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`HintMode`: the requested or resolved TrueType hinting target.

Deviation: the Rust enum (unit variants) is an Int code `HM_*`; the `const fn` predicates of the
Rust impl are functions `hm_*`. Moved out of `mod.rs` so sub-modules can use it without a cycle.
"""

comptime HM_NONE = 0
comptime HM_VERTICAL = 1
comptime HM_MONO = 2
comptime HM_SMOOTH_LCD = 3
comptime HM_AUTO_LIGHT = 4
comptime HM_AUTO_FALLBACK = 5
comptime HM_AUTO_FALLBACK_LCD = 6


def hm_is_smooth(mode: Int) -> Bool:
    return (
        mode == HM_VERTICAL
        or mode == HM_SMOOTH_LCD
        or mode == HM_AUTO_LIGHT
        or mode == HM_AUTO_FALLBACK
        or mode == HM_AUTO_FALLBACK_LCD
    )


def hm_preserves_linear_metrics(mode: Int) -> Bool:
    return (
        mode == HM_VERTICAL
        or mode == HM_SMOOTH_LCD
        or mode == HM_AUTO_LIGHT
        or mode == HM_AUTO_FALLBACK
        or mode == HM_AUTO_FALLBACK_LCD
    )


def hm_backward_compatibility(mode: Int, instruct_control: UInt8) -> Bool:
    """v40 backward-compatibility flag for `mode` and the `INSTCTRL` byte."""
    return hm_preserves_linear_metrics(mode) or (
        hm_is_smooth(mode) and (instruct_control & 0x04) == 0
    )
