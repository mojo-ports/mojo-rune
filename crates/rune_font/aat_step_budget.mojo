# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Saturating transition budget for AAT state-machine passes."""

def aat_step_budget(glyph_count: UInt64) -> UInt64:
    comptime BASE:UInt64=4096
    comptime FACTOR:UInt64=64
    comptime MAX:UInt64=0xFFFFFFFFFFFFFFFF
    if glyph_count>(MAX-BASE)//FACTOR:
        return MAX
    return glyph_count*FACTOR+BASE
