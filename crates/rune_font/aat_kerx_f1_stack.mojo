# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Update the bounded eight-entry action stack used by kerx format 1."""


def aat_kerx_f1_stack_step(
    mut stack: List[UInt32], depth: Int, index: UInt32, flags: UInt16, is_eot: Bool
) -> Int:
    var next_depth = depth
    if (flags & 0x2000) != 0:
        next_depth = 0
    if (flags & 0x8000) != 0 and not is_eot:
        if next_depth == 8:
            for i in range(7):
                stack[i] = stack[i + 1]
            next_depth -= 1
        stack[next_depth] = index
        next_depth += 1
    return next_depth
