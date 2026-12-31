# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/style/mod.rs `compute_style_flags`
# (STYLE_SIMPLE_BOX bit) and style/cold.rs `is_simple_box`.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""STYLE_SIMPLE_BOX derivation for a plain `LayoutStyle`.

Derives the 4-bit style mask that `SlotMeta` packs (`style_flags_mask`): the three CACHE_* bits and
STYLE_SIMPLE_BOX. The CACHE_* derivation is a copy of `rune_layout.solver.compute_style_cache_flags`:
`solver` imports the store, so the store cannot import it back. `test_store_slot_upstream` checks
that the two agree. The STYLE_SIMPLE_BOX bit is set when the node is visible, in flow, has
non-negative padding, and a box model with no border, inset, contain, aspect ratio, overflow,
percent or negative margins, non-border-box sizing, RTL direction, or non-finite grow/shrink.
Margin sums must stay within `EXTREME_LAYOUT_COORD`.
"""
from rune_layout.geom import is_finite
from rune_layout.length import Len, LenRect
from rune_layout.style import LayoutStyle
from rune_layout.types import BoxSizing, Direction, Display, Overflow
from rune_layout.store.slot import STYLE_SIMPLE_BOX, CACHE_IGNORE_PW, CACHE_IGNORE_PH, CACHE_MAY_CLAMP_PW

# Upstream `EXTREME_LAYOUT_COORD`: f32::MAX * 0.125.
comptime EXTREME_LAYOUT_COORD: Float32 = Float32.max_finite * 0.125


def _is_zero_length(v: Len) -> Bool:
    return v.is_length() and v.value == 0.0


def _margin_side_ok(m: Len) -> Bool:
    return m.is_length() and is_finite(m.value) and m.value >= 0.0


def _rect_has_pct(r: LenRect) -> Bool:
    return r.left.uses_percentage() or r.right.uses_percentage() or r.top.uses_percentage() or r.bottom.uses_percentage()


def _cache_bits(st: LayoutStyle) -> UInt8:
    """The CACHE_IGNORE_PW / CACHE_MAY_CLAMP_PW / CACHE_IGNORE_PH bits (copy of solver's derivation)."""
    var size = st.size()
    var mn = st.min_size()
    var mx = st.max_size()
    var pad_pct = _rect_has_pct(st.padding())
    var bm_w_ok = not st.aspect_ratio().s and not _rect_has_pct(st.border()) and not _rect_has_pct(st.margin())
    var other_w_pct = mn.width.uses_percentage() or mx.width.uses_percentage() or pad_pct
    var flags: UInt8 = 0
    if not size.width.uses_percentage() and not other_w_pct and bm_w_ok:
        flags |= CACHE_IGNORE_PW
    elif size.width.is_percent() and not other_w_pct and mx.width.is_length() and bm_w_ok:
        flags |= CACHE_MAY_CLAMP_PW
    if (
        not size.height.uses_percentage()
        and not mn.height.uses_percentage()
        and not mx.height.uses_percentage()
        and not st.aspect_ratio().s
    ):
        flags |= CACHE_IGNORE_PH
    return flags


def style_flags_mask(st: LayoutStyle) -> UInt8:
    """The 4-bit style mask stored in `SlotMeta` for `st` (upstream `LayoutStyle::compute_style_flags`)."""
    return _cache_bits(st) | style_simple_box_flag(st)


def style_simple_box_flag(st: LayoutStyle) -> UInt8:
    """Returns `STYLE_SIMPLE_BOX` when `st` is a simple box, else 0 (upstream `compute_style_flags`)."""
    if st.display() == Display.None_:
        return 0
    if st.position().is_out_of_flow():
        return 0
    var pad = st.padding()
    if pad.left.value < 0.0 or pad.right.value < 0.0 or pad.top.value < 0.0 or pad.bottom.value < 0.0:
        return 0
    if st.overflow_x != Overflow.Visible or st.overflow_y != Overflow.Visible:
        return 0
    if st.contain().bits != 0 or st.aspect_ratio().s:
        return 0
    if st.box_sizing() != BoxSizing.BorderBox or st.direction() != Direction.Ltr:
        return 0
    if not is_finite(st.flex_grow()) or not is_finite(st.flex_shrink()):
        return 0
    var bor = st.border()
    if not (_is_zero_length(bor.left) and _is_zero_length(bor.right) and _is_zero_length(bor.top) and _is_zero_length(bor.bottom)):
        return 0
    var ins = st.inset()
    if not (ins.left.is_auto() and ins.right.is_auto() and ins.top.is_auto() and ins.bottom.is_auto()):
        return 0
    var mar = st.margin()
    if not (_margin_side_ok(mar.left) and _margin_side_ok(mar.right) and _margin_side_ok(mar.top) and _margin_side_ok(mar.bottom)):
        return 0
    if mar.left.value + mar.right.value > EXTREME_LAYOUT_COORD:
        return 0
    if mar.top.value + mar.bottom.value > EXTREME_LAYOUT_COORD:
        return 0
    return STYLE_SIMPLE_BOX
