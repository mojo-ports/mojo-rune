# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Reverse kerx glyph order and invert each attachment chain."""


def aat_kerx_flip_glyphs(ids: Span[UInt16, _], chains: Span[Int32, _]) -> Tuple[List[UInt16], List[Int32]]:
    var flipped_ids = List[UInt16]()
    var flipped_chains = List[Int32]()
    var count = min(len(ids), len(chains))
    for index in range(count - 1, -1, -1):
        flipped_ids.append(ids[index])
        flipped_chains.append(-chains[index])
    return (flipped_ids^, flipped_chains^)
