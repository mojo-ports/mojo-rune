# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/enter_delay.rs (El::enter_delay, El::exit_delay).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`enter_delay` and `exit_delay`: hold an element's entrance or exit for some seconds before it plays.

Stored on `ElRare` only. The clock, the transition and the Reduce Motion rules that read them are not ported.
A value that is not finite or is negative is `0`.
"""
from std.math import isfinite

from rune_el.el_el import El


def _clean_seconds(s: Float32) -> Float32:
    return s if (isfinite(s) and s > 0.0) else Float32(0.0)


def enter_delay[S: AnyType](var e: El[S], seconds: Float32) -> El[S]:
    e.nodes[0].cold.rare.enter_delay = _clean_seconds(seconds)
    return e^


def exit_delay[S: AnyType](var e: El[S], seconds: Float32) -> El[S]:
    e.nodes[0].cold.rare.exit_delay = _clean_seconds(seconds)
    return e^
