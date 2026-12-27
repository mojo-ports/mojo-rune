# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/scratch/helpers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Alignment fallback / offset helpers and scrollable-overflow contribution (shared by flex, grid, OOF)."""
from rune_layout.geom import Rect, Point, Size, Rc, Sz
from rune_layout.types import AlignItems, AlignItemsKeyword, AlignContent, AlignContentKeyword, Overflow, Contain


def resolve_self_alignment_safety(a: AlignItems, overflows: Bool) -> AlignItemsKeyword:
    if a.is_safe() and overflows:
        return AlignItemsKeyword.Start
    return a.keyword


def apply_alignment_fallback(free_space: Float32, num_items: Int, mode: AlignContent) -> AlignContentKeyword:
    var keyword = mode.keyword
    if keyword == AlignContentKeyword.Normal:
        keyword = AlignContentKeyword.Stretch
    var is_safe = mode.is_safe()
    if num_items <= 1 or free_space <= 0.0:
        match keyword:
            case AlignContentKeyword.Stretch | AlignContentKeyword.SpaceBetween:
                keyword = AlignContentKeyword.FlexStart
                is_safe = True
            case AlignContentKeyword.SpaceAround | AlignContentKeyword.SpaceEvenly:
                keyword = AlignContentKeyword.Center
                is_safe = True
            case _:
                pass
    if free_space <= 0.0 and is_safe:
        return AlignContentKeyword.Start
    return keyword


def compute_alignment_offset(
    free_space: Float32,
    num_items: Int,
    gap: Float32,
    mode: AlignContentKeyword,
    layout_is_flex_reversed: Bool,
    is_first: Bool,
) -> Float32:
    if is_first:
        match mode:
            case AlignContentKeyword.Start | AlignContentKeyword.Normal | AlignContentKeyword.Stretch | AlignContentKeyword.SpaceBetween:
                return 0.0
            case AlignContentKeyword.FlexStart:
                return free_space if layout_is_flex_reversed else Float32(0.0)
            case AlignContentKeyword.End:
                return free_space
            case AlignContentKeyword.FlexEnd:
                return Float32(0.0) if layout_is_flex_reversed else free_space
            case AlignContentKeyword.Center:
                return free_space / 2.0
            case AlignContentKeyword.SpaceAround:
                if free_space >= 0.0 and num_items > 0:
                    return (free_space / Float32(num_items)) / 2.0
                return free_space / 2.0
            case AlignContentKeyword.SpaceEvenly:
                if free_space >= 0.0:
                    return free_space / Float32(num_items + 1)
                return free_space / 2.0
    var free = max(free_space, 0.0)
    var extra = Float32(0.0)
    match mode:
        case AlignContentKeyword.SpaceBetween:
            if num_items > 1:
                extra = free / Float32(num_items - 1)
        case AlignContentKeyword.SpaceAround:
            if num_items > 0:
                extra = free / Float32(num_items)
        case AlignContentKeyword.SpaceEvenly:
            extra = free / Float32(num_items + 1)
        case _:
            pass
    return gap + extra


def compute_scrollable_overflow_contribution(
    location: Point[Float32],
    size: Sz,
    scrollable_overflow_rect: Rc,
    ov_x: Overflow,
    ov_y: Overflow,
    contain: Contain,
    parent_is_scroll_container: Bool,
) -> Rc:
    var is_scroll = ov_x.is_scroll_container() or ov_y.is_scroll_container()
    var contained = contain.contains_scrollable_overflow()
    var prop_x = (not is_scroll) and (not contained) and ov_x == Overflow.Visible
    var prop_y = (not is_scroll) and (not contained) and ov_y == Overflow.Visible
    var end_w = max(size.width, scrollable_overflow_rect.right) if prop_x else size.width
    var end_h = max(size.height, scrollable_overflow_rect.bottom) if prop_y else size.height
    if end_w <= 0.0 or end_h <= 0.0:
        return Rc(0.0, 0.0, 0.0, 0.0)
    var start_x = min(Float32(0.0), scrollable_overflow_rect.left) if prop_x else Float32(0.0)
    var start_y = min(Float32(0.0), scrollable_overflow_rect.top) if prop_y else Float32(0.0)
    var contribution = Rc(location.x + start_x, location.x + end_w, location.y + start_y, location.y + end_h)
    if parent_is_scroll_container and (contribution.right <= 0.0 or contribution.bottom <= 0.0):
        return Rc(0.0, 0.0, 0.0, 0.0)
    return contribution
