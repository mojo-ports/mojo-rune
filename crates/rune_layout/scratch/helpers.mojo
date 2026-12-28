# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/scratch/helpers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flex/grid axis accessors and sizing-keyword resolution. The alignment fallback, offset and
scrollable-overflow helpers are in `rune_layout.helpers` (import them from there).

Rust's `AbsoluteAxis` is modelled as `Bool` (`True` = horizontal) because the Mojo port has no such enum."""
from rune_layout.geom import Opt, Size, Rect, Point, AvailableSpace
from rune_layout.length import Len, MIN_CONTENT_TAG, MAX_CONTENT_TAG, FIT_CONTENT_PX_TAG, FIT_CONTENT_PERCENT_TAG, FIT_CONTENT_KEYWORD_TAG, STRETCH_TAG
from rune_layout.types import FlexDirection, FlexWrap, Overflow


def dir_main_axis_horizontal(dir: FlexDirection) -> Bool:
    return dir.is_row()


def dir_cross_axis_horizontal(dir: FlexDirection) -> Bool:
    return not dir.is_row()


def wrap_is_multi_line(wrap: FlexWrap) -> Bool:
    return wrap != FlexWrap.NoWrap


def wrap_is_reverse(wrap: FlexWrap) -> Bool:
    return wrap == FlexWrap.WrapReverse


def overflow_auto_min(overflow: Overflow) -> Opt:
    return Opt.of(0.0) if overflow.is_scroll_container() else Opt.none()


def sum_axis_gaps(gap: Float32, num_items: Int) -> Float32:
    if num_items <= 1:
        return 0.0
    return gap * Float32(num_items - 1)


# --- SizeAxisExt (Size<T> main/cross accessors)
def size_main_axis[T: ImplicitlyCopyable & Deinitable](s: Size[T], dir: FlexDirection) -> T:
    return s.width if dir.is_row() else s.height


def size_cross_axis[T: ImplicitlyCopyable & Deinitable](s: Size[T], dir: FlexDirection) -> T:
    return s.height if dir.is_row() else s.width


def size_with_main_axis[T: ImplicitlyCopyable & Deinitable](s: Size[T], dir: FlexDirection, value: T) -> Size[T]:
    var r = s
    if dir.is_row():
        r.width = value
    else:
        r.height = value
    return r


def size_with_cross_axis[T: ImplicitlyCopyable & Deinitable](s: Size[T], dir: FlexDirection, value: T) -> Size[T]:
    var r = s
    if dir.is_row():
        r.height = value
    else:
        r.width = value
    return r


# --- RectAxisExt (Rect<T> edge accessors; zip_with_size takes a closure and is not ported)
def rect_main_start[T: ImplicitlyCopyable & Deinitable](r: Rect[T], dir: FlexDirection) -> T:
    return r.left if dir.is_row() else r.top


def rect_main_end[T: ImplicitlyCopyable & Deinitable](r: Rect[T], dir: FlexDirection) -> T:
    return r.right if dir.is_row() else r.bottom


def rect_cross_start[T: ImplicitlyCopyable & Deinitable](r: Rect[T], dir: FlexDirection) -> T:
    return r.top if dir.is_row() else r.left


def rect_cross_end[T: ImplicitlyCopyable & Deinitable](r: Rect[T], dir: FlexDirection) -> T:
    return r.bottom if dir.is_row() else r.right


# --- RectAxisSumExt (Rect<Float32> summed along an axis)
def rect_main_axis_sum(r: Rect[Float32], dir: FlexDirection) -> Float32:
    return r.left + r.right if dir.is_row() else r.top + r.bottom


def rect_cross_axis_sum(r: Rect[Float32], dir: FlexDirection) -> Float32:
    return r.top + r.bottom if dir.is_row() else r.left + r.right


# --- PointAxisExt
def point_main_axis[T: ImplicitlyCopyable & Deinitable](p: Point[T], dir: FlexDirection) -> T:
    return p.x if dir.is_row() else p.y


def point_cross_axis[T: ImplicitlyCopyable & Deinitable](p: Point[T], dir: FlexDirection) -> T:
    return p.y if dir.is_row() else p.x


@fieldwise_init
struct SizingKeywordResolution(Copyable, ImplicitlyCopyable):
    """Rust `Option<SizingKeywordResolution>`: `present` false is None; `measure` picks `space`, else `exact`."""

    var present: Bool
    var measure: Bool
    var space: AvailableSpace
    var exact: Float32

    @staticmethod
    def none() -> SizingKeywordResolution:
        return SizingKeywordResolution(False, False, AvailableSpace.max_content(), 0.0)

    @staticmethod
    def measure_of(space: AvailableSpace) -> SizingKeywordResolution:
        return SizingKeywordResolution(True, True, space, 0.0)

    @staticmethod
    def exact_of(v: Float32) -> SizingKeywordResolution:
        return SizingKeywordResolution(True, False, AvailableSpace.max_content(), v)


def resolve_sizing_keyword(style: Len, stretch_size: Opt, percent_resolution_basis: Opt) -> SizingKeywordResolution:
    var tag = style.tag
    if tag == MIN_CONTENT_TAG:
        return SizingKeywordResolution.measure_of(AvailableSpace.min_content())
    if tag == MAX_CONTENT_TAG:
        return SizingKeywordResolution.measure_of(AvailableSpace.max_content())
    if tag == FIT_CONTENT_PX_TAG:
        return SizingKeywordResolution.measure_of(AvailableSpace.definite(style.value))
    if tag == FIT_CONTENT_PERCENT_TAG:
        if percent_resolution_basis.is_some():
            return SizingKeywordResolution.measure_of(
                AvailableSpace.definite(percent_resolution_basis.v * style.value)
            )
        return SizingKeywordResolution.none()
    if tag == FIT_CONTENT_KEYWORD_TAG:
        if stretch_size.is_some():
            return SizingKeywordResolution.measure_of(AvailableSpace.definite(stretch_size.v))
        return SizingKeywordResolution.none()
    if tag == STRETCH_TAG:
        if stretch_size.is_some():
            return SizingKeywordResolution.exact_of(stretch_size.v)
        return SizingKeywordResolution.none()
    return SizingKeywordResolution.none()
