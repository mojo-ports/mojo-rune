# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs (common_start, common_end)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared prefix and suffix lengths of two byte strings."""


def common_start(a: String, b: String) -> Int:
    """How many bytes two texts share from their start."""
    var x = a.as_bytes()
    var y = b.as_bytes()
    var n = min(len(x), len(y))
    var at = 0
    while at < n and x[at] == y[at]:
        at += 1
    return at


def common_end(a: String, b: String) -> Int:
    """How many bytes two texts share at their end."""
    var x = a.as_bytes()
    var y = b.as_bytes()
    var n = min(len(x), len(y))
    var at = 0
    while at < n and x[len(x) - 1 - at] == y[len(y) - 1 - at]:
        at += 1
    return at
