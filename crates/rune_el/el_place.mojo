# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/layout.rs, crates/rune-el/src/el/layout/place.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Placement enums and grid track sizing for the El layout setters.

Upstream names `AlignContent`, `JustifyItems`, `JustifySelf` and `GridAutoFlow` clash with the layout crate's own types
in one Mojo namespace, so the El-level enums carry an `El` prefix. `GridTrack` is `ElGridTrack` for the same reason;
`to_taffy` maps it onto the layout port's `GridTrack`.
"""
from std.math import isfinite

from rune_layout.length import GridTrack
from rune_layout.types import (
    AlignContent,
    AlignContentKeyword,
    AlignItems,
    AlignItemsKeyword,
    GridAutoFlow,
)


enum ElAlignContent(Copyable, ImplicitlyCopyable):
    case Normal
    case Start
    case End
    case FlexStart
    case FlexEnd
    case Center
    case Stretch
    case SpaceBetween
    case SpaceEvenly
    case SpaceAround

    def to_taffy(self) -> AlignContent:
        match self:
            case ElAlignContent.Normal:
                return AlignContent.new(AlignContentKeyword.Normal)
            case ElAlignContent.Start:
                return AlignContent.new(AlignContentKeyword.Start)
            case ElAlignContent.End:
                return AlignContent.new(AlignContentKeyword.End)
            case ElAlignContent.FlexStart:
                return AlignContent.new(AlignContentKeyword.FlexStart)
            case ElAlignContent.FlexEnd:
                return AlignContent.new(AlignContentKeyword.FlexEnd)
            case ElAlignContent.Center:
                return AlignContent.new(AlignContentKeyword.Center)
            case ElAlignContent.Stretch:
                return AlignContent.new(AlignContentKeyword.Stretch)
            case ElAlignContent.SpaceBetween:
                return AlignContent.new(AlignContentKeyword.SpaceBetween)
            case ElAlignContent.SpaceEvenly:
                return AlignContent.new(AlignContentKeyword.SpaceEvenly)
            case ElAlignContent.SpaceAround:
                return AlignContent.new(AlignContentKeyword.SpaceAround)


enum ElJustifyItems(Copyable, ImplicitlyCopyable):
    case Normal
    case Start
    case End
    case FlexStart
    case FlexEnd
    case SelfStart
    case SelfEnd
    case Center
    case Baseline
    case Stretch

    def to_taffy(self) -> AlignItems:
        match self:
            case ElJustifyItems.Normal:
                return AlignItems.new(AlignItemsKeyword.Normal)
            case ElJustifyItems.Start:
                return AlignItems.new(AlignItemsKeyword.Start)
            case ElJustifyItems.End:
                return AlignItems.new(AlignItemsKeyword.End)
            case ElJustifyItems.FlexStart:
                return AlignItems.new(AlignItemsKeyword.FlexStart)
            case ElJustifyItems.FlexEnd:
                return AlignItems.new(AlignItemsKeyword.FlexEnd)
            case ElJustifyItems.SelfStart:
                return AlignItems.new(AlignItemsKeyword.SelfStart)
            case ElJustifyItems.SelfEnd:
                return AlignItems.new(AlignItemsKeyword.SelfEnd)
            case ElJustifyItems.Center:
                return AlignItems.new(AlignItemsKeyword.Center)
            case ElJustifyItems.Baseline:
                return AlignItems.new(AlignItemsKeyword.Baseline)
            case ElJustifyItems.Stretch:
                return AlignItems.new(AlignItemsKeyword.Stretch)


enum ElJustifySelf(Copyable, ImplicitlyCopyable):
    """`Auto` maps to no explicit `justify-self` (upstream `None`)."""

    case Auto
    case Start
    case End
    case FlexStart
    case FlexEnd
    case SelfStart
    case SelfEnd
    case Center
    case Baseline
    case Stretch

    def is_auto(self) -> Bool:
        match self:
            case ElJustifySelf.Auto:
                return True
            case _:
                return False

    def to_taffy(self) -> AlignItems:
        """The aligned value; meaningless for `Auto` (check `is_auto` first)."""
        match self:
            case ElJustifySelf.Auto:
                return AlignItems.new(AlignItemsKeyword.Normal)
            case ElJustifySelf.Start:
                return AlignItems.new(AlignItemsKeyword.Start)
            case ElJustifySelf.End:
                return AlignItems.new(AlignItemsKeyword.End)
            case ElJustifySelf.FlexStart:
                return AlignItems.new(AlignItemsKeyword.FlexStart)
            case ElJustifySelf.FlexEnd:
                return AlignItems.new(AlignItemsKeyword.FlexEnd)
            case ElJustifySelf.SelfStart:
                return AlignItems.new(AlignItemsKeyword.SelfStart)
            case ElJustifySelf.SelfEnd:
                return AlignItems.new(AlignItemsKeyword.SelfEnd)
            case ElJustifySelf.Center:
                return AlignItems.new(AlignItemsKeyword.Center)
            case ElJustifySelf.Baseline:
                return AlignItems.new(AlignItemsKeyword.Baseline)
            case ElJustifySelf.Stretch:
                return AlignItems.new(AlignItemsKeyword.Stretch)


enum ElGridAutoFlow(Copyable, ImplicitlyCopyable):
    case Row
    case Column
    case RowDense
    case ColumnDense

    def to_taffy(self) -> GridAutoFlow:
        match self:
            case ElGridAutoFlow.Row:
                return GridAutoFlow.Row
            case ElGridAutoFlow.Column:
                return GridAutoFlow.Column
            case ElGridAutoFlow.RowDense:
                return GridAutoFlow.RowDense
            case ElGridAutoFlow.ColumnDense:
                return GridAutoFlow.ColumnDense


def _non_neg(v: Float32) -> Float32:
    return max(v, Float32(0.0)) if isfinite(v) else Float32(0.0)


# Sizing kinds (upstream `GridTrackSizing`).
comptime _SZ_MIN_SHARE = 0
comptime _SZ_AUTO = 1
comptime _SZ_MIN_CONTENT = 2
comptime _SZ_MAX_CONTENT = 3
comptime _SZ_FIT_CONTENT = 4
comptime _SZ_FR = 5
comptime _SZ_MINMAX = 6

# Bound kinds (upstream `MinTrackBound` / `MaxTrackBound`).
comptime _B_LENGTH = 0
comptime _B_AUTO = 1
comptime _B_MIN_CONTENT = 2
comptime _B_MAX_CONTENT = 3
comptime _B_FR = 4  # max bounds only


@fieldwise_init
struct ElGridTrack(Copyable, ImplicitlyCopyable):
    """One grid track as the El builders take it (`min`/`share` public upstream)."""

    var min: Float32
    var share: Float32
    var sizing: Int
    var fit_max: Float32  # FitContent(max)
    var min_bound: Int  # MinMax bounds
    var min_bound_v: Float32
    var max_bound: Int
    var max_bound_v: Float32

    @staticmethod
    def new(min: Float32, share: Float32) -> ElGridTrack:
        return ElGridTrack(min, share, _SZ_MIN_SHARE, 0.0, 0, 0.0, 0, 0.0)

    @staticmethod
    def fixed(width: Float32) -> ElGridTrack:
        return ElGridTrack(width, 0.0, _SZ_MIN_SHARE, 0.0, 0, 0.0, 0, 0.0)

    @staticmethod
    def fr(share: Float32) -> ElGridTrack:
        return ElGridTrack(0.0, share, _SZ_FR, 0.0, 0, 0.0, 0, 0.0)

    @staticmethod
    def auto() -> ElGridTrack:
        return ElGridTrack(0.0, 0.0, _SZ_AUTO, 0.0, 0, 0.0, 0, 0.0)

    @staticmethod
    def min_content() -> ElGridTrack:
        return ElGridTrack(0.0, 0.0, _SZ_MIN_CONTENT, 0.0, 0, 0.0, 0, 0.0)

    @staticmethod
    def max_content() -> ElGridTrack:
        return ElGridTrack(0.0, 0.0, _SZ_MAX_CONTENT, 0.0, 0, 0.0, 0, 0.0)

    @staticmethod
    def fit_content(max: Float32) -> ElGridTrack:
        return ElGridTrack(0.0, 0.0, _SZ_FIT_CONTENT, max, 0, 0.0, 0, 0.0)

    def _min_bound_kind(self) -> Tuple[Int, Float32]:
        if self.sizing == _SZ_MIN_SHARE:
            return (_B_LENGTH, self.min)
        if self.sizing == _SZ_AUTO or self.sizing == _SZ_FIT_CONTENT or self.sizing == _SZ_FR:
            return (_B_AUTO, Float32(0.0))
        if self.sizing == _SZ_MIN_CONTENT:
            return (_B_MIN_CONTENT, Float32(0.0))
        if self.sizing == _SZ_MAX_CONTENT:
            return (_B_MAX_CONTENT, Float32(0.0))
        return (self.min_bound, self.min_bound_v)

    def _max_bound_kind(self) -> Tuple[Int, Float32]:
        if self.sizing == _SZ_MIN_SHARE:
            if self.share > 0.0 and isfinite(self.share):
                return (_B_FR, self.share)
            return (_B_LENGTH, self.min)
        if self.sizing == _SZ_AUTO:
            return (_B_AUTO, Float32(0.0))
        if self.sizing == _SZ_MIN_CONTENT:
            return (_B_MIN_CONTENT, Float32(0.0))
        if self.sizing == _SZ_MAX_CONTENT:
            return (_B_MAX_CONTENT, Float32(0.0))
        if self.sizing == _SZ_FIT_CONTENT:
            return (_B_LENGTH, self.fit_max)
        if self.sizing == _SZ_FR:
            return (_B_FR, self.share)
        return (self.max_bound, self.max_bound_v)

    @staticmethod
    def minmax(min: ElGridTrack, max: ElGridTrack) -> ElGridTrack:
        var mn = min._min_bound_kind()
        var mx = max._max_bound_kind()
        var min_val = mn[1] if mn[0] == _B_LENGTH else Float32(0.0)
        var share_val = mx[1] if mx[0] == _B_FR else Float32(0.0)
        return ElGridTrack(min_val, share_val, _SZ_MINMAX, 0.0, mn[0], mn[1], mx[0], mx[1])

    def to_taffy(self) -> GridTrack:
        if self.sizing == _SZ_MIN_SHARE:
            return GridTrack.from_min_share(self.min, self.share)
        if self.sizing == _SZ_AUTO:
            return GridTrack.auto()
        if self.sizing == _SZ_MIN_CONTENT:
            return GridTrack.min_content()
        if self.sizing == _SZ_MAX_CONTENT:
            return GridTrack.max_content()
        if self.sizing == _SZ_FIT_CONTENT:
            return GridTrack.fit_content_px(_non_neg(self.fit_max))
        if self.sizing == _SZ_FR:
            return GridTrack.fr(_non_neg(self.share))
        var lo: GridTrack
        if self.min_bound == _B_LENGTH:
            lo = GridTrack.fixed(_non_neg(self.min_bound_v))
        elif self.min_bound == _B_AUTO:
            lo = GridTrack.auto()
        elif self.min_bound == _B_MIN_CONTENT:
            lo = GridTrack.min_content()
        else:
            lo = GridTrack.max_content()
        var hi: GridTrack
        if self.max_bound == _B_LENGTH:
            hi = GridTrack.fixed(_non_neg(self.max_bound_v))
        elif self.max_bound == _B_AUTO:
            hi = GridTrack.auto()
        elif self.max_bound == _B_MIN_CONTENT:
            hi = GridTrack.min_content()
        elif self.max_bound == _B_MAX_CONTENT:
            hi = GridTrack.max_content()
        else:
            hi = GridTrack.fr(_non_neg(self.max_bound_v))
        return GridTrack.minmax(lo, hi)
