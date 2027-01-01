# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/scroll.rs (ScrollEdges drag-kind bits),
# crates/rune-el/src/el/scroll/drag_pointer_kinds.rs (El::scroll_drag_pointer_kinds, El::scroll_mouse_drag).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-viewport drag-to-scroll pointer-kind filter, stored in the `always_bounce` bits of `ScrollEdges`.

Bits 4..6 of `always_bounce` hold the mask of pointer kinds that may drag-scroll, XOR'd with the default
(`Touch`), so 0 means touch-only. The functions take `ScrollEdges` by `mut` where upstream mutates `cold_mut()`.
"""
from rune_el.el.rare import ScrollEdges
from rune_el.shared_types_86_50 import PointerKind


comptime DRAG_KIND_MOUSE: UInt8 = 1
comptime DRAG_KIND_TOUCH: UInt8 = 2
comptime DRAG_KIND_PEN: UInt8 = 4
comptime DRAG_KINDS_ALL: UInt8 = DRAG_KIND_MOUSE | DRAG_KIND_TOUCH | DRAG_KIND_PEN
comptime DRAG_KINDS_DEFAULT: UInt8 = DRAG_KIND_TOUCH
comptime DRAG_KINDS_SHIFT: UInt8 = 4
comptime DRAG_KINDS_BITS: UInt8 = DRAG_KINDS_ALL << DRAG_KINDS_SHIFT


def drag_pointer_kind_bit(kind: PointerKind) -> UInt8:
    """`ScrollEdges::drag_pointer_kind_bit`."""
    if kind == PointerKind.Mouse:
        return DRAG_KIND_MOUSE
    if kind == PointerKind.Touch:
        return DRAG_KIND_TOUCH
    return DRAG_KIND_PEN


def drag_pointer_kinds_mask_from(kinds: List[PointerKind]) -> UInt8:
    """`ScrollEdges::drag_pointer_kinds_mask_from`: the OR of the kinds' bits; an empty list gives 0."""
    var mask: UInt8 = 0
    for kind in kinds:
        mask = mask | drag_pointer_kind_bit(kind)
    return mask


def drag_pointer_kinds_mask(edges: ScrollEdges) -> UInt8:
    """`ScrollEdges::drag_pointer_kinds_mask`."""
    return ((edges.always_bounce & DRAG_KINDS_BITS) >> DRAG_KINDS_SHIFT) ^ DRAG_KINDS_DEFAULT


def with_drag_pointer_kinds_mask(cur_always_bounce: UInt8, mask: UInt8) -> UInt8:
    """`ScrollEdges::with_drag_pointer_kinds_mask`: replaces the drag-kind bits, keeps the other bits."""
    var encoded = ((mask & DRAG_KINDS_ALL) ^ DRAG_KINDS_DEFAULT) << DRAG_KINDS_SHIFT
    return (cur_always_bounce & (UInt8(255) ^ DRAG_KINDS_BITS)) | encoded


def allows_drag_pointer_kind(edges: ScrollEdges, kind: PointerKind) -> Bool:
    """`ScrollEdges::allows_drag_pointer_kind`."""
    return (drag_pointer_kinds_mask(edges) & drag_pointer_kind_bit(kind)) != 0


def set_scroll_drag_pointer_kinds(mut edges: ScrollEdges, kinds: List[PointerKind]):
    """`El::set_scroll_drag_pointer_kinds`."""
    edges.always_bounce = with_drag_pointer_kinds_mask(edges.always_bounce, drag_pointer_kinds_mask_from(kinds))


def set_scroll_mouse_drag(mut edges: ScrollEdges, enabled: Bool):
    """`El::set_scroll_mouse_drag`: toggles only the `Mouse` bit."""
    var cur = drag_pointer_kinds_mask(edges)
    var next = (cur | DRAG_KIND_MOUSE) if enabled else (cur & (UInt8(255) ^ DRAG_KIND_MOUSE))
    edges.always_bounce = with_drag_pointer_kinds_mask(edges.always_bounce, next)
