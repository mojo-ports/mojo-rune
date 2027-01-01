# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/growth.rs (joined_row_face, streaming,
# arrives_whole, adaptive_stream, fold_glide, fold_feather, whole_rows, exact_rows).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Growth-row setters. Stored on `ElRare` and on the layout style; no growth engine reads them yet.

Not ported: `El::growth(GrowthSpec)` (no `GrowthSpec` in rune_el yet) and `crate::growth`'s height stepping.
`fold_glide` keeps the feather that `fold_feather` set earlier, as upstream does.
"""
from rune_motion.spring import Spring

from rune_el.el_el import El


def joined_row_face[S: AnyType](var e: El[S], face: String) -> El[S]:
    e.nodes[0].cold.rare.joined_row_face = Optional[String](face)
    return e^


def streaming[S: AnyType](var e: El[S], on: Bool) -> El[S]:
    e.nodes[0].cold.rare.streaming = on
    return e^


def arrives_whole[S: AnyType](var e: El[S]) -> El[S]:
    e.nodes[0].cold.rare.whole = True
    return e^


def adaptive_stream[S: AnyType](var e: El[S], clearance: Float32) -> El[S]:
    """`clearance` is clamped to `0` at least (NaN too, as Rust's `max`)."""
    var c = clearance if clearance > 0.0 else Float32(0.0)
    e.nodes[0].cold.rare.adaptive_stream = Optional[Float32](c)
    return e^


def fold_glide[S: AnyType](var e: El[S], spring: Spring) -> El[S]:
    e.nodes[0].cold.rare.whole = True
    e.nodes[0].cold.rare.fold_glide = Optional[Spring](spring)
    return e^


def fold_feather[S: AnyType](var e: El[S], pt: Float32) -> El[S]:
    """Only applies once `fold_glide` has been called; otherwise it does nothing (upstream debug-asserts)."""
    if e.nodes[0].cold.rare.fold_glide:
        var p = pt if pt > 0.0 else Float32(0.0)
        e.nodes[0].cold.rare.fold_feather = Optional[Float32](p)
    return e^


def whole_rows[S: AnyType](var e: El[S]) -> El[S]:
    e.nodes[0].style.set_whole_rows()
    return e^


def exact_rows[S: AnyType](var e: El[S]) -> El[S]:
    e.nodes[0].style.set_no_whole_rows()
    return e^
