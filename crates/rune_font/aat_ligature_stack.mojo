# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Restore stored AAT ligature positions to the bounded action stack."""

def aat_restore_ligature_stack(mut stack: List[UInt32], stored: Span[UInt32, _]):
    var index=len(stored)
    while index>0:
        index-=1
        if len(stack)<16:
            stack.append(stored[index])
