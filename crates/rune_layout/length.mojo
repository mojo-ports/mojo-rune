# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/length/{mod,grid,helpers}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tagged CSS lengths (`CompactLength`) plus grid track definitions and placements.

`Dimension`, `LengthPercentage` and `LengthPercentageAuto` all share the single `Len` struct
(upstream wraps the same `CompactLength` in three newtypes).
"""
from rune_layout.geom import Opt, Size, Rect, Line

comptime LENGTH_TAG: UInt8 = 0
comptime PERCENT_TAG: UInt8 = 1
comptime AUTO_TAG: UInt8 = 2
comptime MIN_CONTENT_TAG: UInt8 = 3
comptime MAX_CONTENT_TAG: UInt8 = 4
comptime FIT_CONTENT_PX_TAG: UInt8 = 5
comptime FIT_CONTENT_PERCENT_TAG: UInt8 = 6
comptime FIT_CONTENT_KEYWORD_TAG: UInt8 = 7
comptime STRETCH_TAG: UInt8 = 8
comptime CONTENT_TAG: UInt8 = 9
comptime FR_TAG: UInt8 = 10


@fieldwise_init
struct Len(Copyable, ImplicitlyCopyable):
    var value: Float32
    var tag: UInt8

    @staticmethod
    def length(v: Float32) -> Len:
        return Len(v, LENGTH_TAG)

    @staticmethod
    def percent(v: Float32) -> Len:
        return Len(v, PERCENT_TAG)

    @staticmethod
    def fr(v: Float32) -> Len:
        return Len(v, FR_TAG)

    @staticmethod
    def zero() -> Len:
        return Len(0.0, LENGTH_TAG)

    @staticmethod
    def auto() -> Len:
        return Len(0.0, AUTO_TAG)

    @staticmethod
    def min_content() -> Len:
        return Len(0.0, MIN_CONTENT_TAG)

    @staticmethod
    def max_content() -> Len:
        return Len(0.0, MAX_CONTENT_TAG)

    @staticmethod
    def fit_content() -> Len:
        return Len(0.0, FIT_CONTENT_KEYWORD_TAG)

    @staticmethod
    def fit_content_px(v: Float32) -> Len:
        return Len(v, FIT_CONTENT_PX_TAG)

    @staticmethod
    def fit_content_percent(v: Float32) -> Len:
        return Len(v, FIT_CONTENT_PERCENT_TAG)

    @staticmethod
    def stretch() -> Len:
        return Len(0.0, STRETCH_TAG)

    @staticmethod
    def content() -> Len:
        return Len(0.0, CONTENT_TAG)

    def is_length(self) -> Bool:
        return self.tag == LENGTH_TAG

    def is_percent(self) -> Bool:
        return self.tag == PERCENT_TAG

    def uses_percentage(self) -> Bool:
        return self.tag == PERCENT_TAG or self.tag == FIT_CONTENT_PERCENT_TAG

    def is_auto(self) -> Bool:
        return self.tag == AUTO_TAG

    def is_fr(self) -> Bool:
        return self.tag == FR_TAG

    def is_min_content(self) -> Bool:
        return self.tag == MIN_CONTENT_TAG

    def is_max_content(self) -> Bool:
        return self.tag == MAX_CONTENT_TAG

    def is_stretch(self) -> Bool:
        return self.tag == STRETCH_TAG

    def is_content(self) -> Bool:
        return self.tag == CONTENT_TAG

    def is_fit_content(self) -> Bool:
        return (
            self.tag == FIT_CONTENT_PX_TAG
            or self.tag == FIT_CONTENT_PERCENT_TAG
            or self.tag == FIT_CONTENT_KEYWORD_TAG
        )

    def is_intrinsic(self) -> Bool:
        return (
            self.tag == AUTO_TAG
            or self.tag == MIN_CONTENT_TAG
            or self.tag == MAX_CONTENT_TAG
            or self.is_fit_content()
        )

    def is_sizing_keyword(self) -> Bool:
        return (
            self.tag == MIN_CONTENT_TAG
            or self.tag == MAX_CONTENT_TAG
            or self.is_fit_content()
            or self.tag == STRETCH_TAG
        )

    def resolve_to_option(self, context: Opt) -> Opt:
        if self.tag == LENGTH_TAG:
            return Opt.of(self.value)
        if self.tag == PERCENT_TAG and context.s:
            return Opt.of(self.value * context.v)
        return Opt.none()

    def resolve_or_zero(self, context: Opt) -> Float32:
        return self.resolve_to_option(context).unwrap_or(0.0)

    def eq(self, o: Len) -> Bool:
        return self.tag == o.tag and self.value == o.value


comptime LenSize = Size[Len]
comptime LenRect = Rect[Len]


def len_rect_zero() -> LenRect:
    return LenRect(Len.zero(), Len.zero(), Len.zero(), Len.zero())


def len_rect_auto() -> LenRect:
    return LenRect(Len.auto(), Len.auto(), Len.auto(), Len.auto())


def resolve_rect_or_zero(r: LenRect, ctx: Opt) -> Rect[Float32]:
    return Rect[Float32](
        r.left.resolve_or_zero(ctx),
        r.right.resolve_or_zero(ctx),
        r.top.resolve_or_zero(ctx),
        r.bottom.resolve_or_zero(ctx),
    )


def resolve_size(s: LenSize, ctx: Size[Opt]) -> Size[Opt]:
    return Size[Opt](s.width.resolve_to_option(ctx.width), s.height.resolve_to_option(ctx.height))


# ---------------------------------------------------------------------------
# Grid track definitions
# ---------------------------------------------------------------------------

comptime MAX_GRID_TRACKS = 4096


enum TrackTag(Copyable, ImplicitlyCopyable):
    case Fixed
    case Percent
    case Fr
    case Auto
    case MinContent
    case MaxContent
    case FitContentPx
    case FitContentPercent


@fieldwise_init
struct GridTrack(Copyable, ImplicitlyCopyable):
    var min_val: Float32
    var max_val: Float32
    var min_tag: TrackTag
    var max_tag: TrackTag

    @staticmethod
    def auto() -> GridTrack:
        return GridTrack(0.0, 0.0, TrackTag.Auto, TrackTag.Auto)

    @staticmethod
    def min_content() -> GridTrack:
        return GridTrack(0.0, 0.0, TrackTag.MinContent, TrackTag.MinContent)

    @staticmethod
    def max_content() -> GridTrack:
        return GridTrack(0.0, 0.0, TrackTag.MaxContent, TrackTag.MaxContent)

    @staticmethod
    def fixed(px: Float32) -> GridTrack:
        return GridTrack(px, px, TrackTag.Fixed, TrackTag.Fixed)

    @staticmethod
    def percent(pct: Float32) -> GridTrack:
        return GridTrack(pct, pct, TrackTag.Percent, TrackTag.Percent)

    @staticmethod
    def fr(share: Float32) -> GridTrack:
        return GridTrack(0.0, share, TrackTag.Auto, TrackTag.Fr)

    @staticmethod
    def fit_content_px(px: Float32) -> GridTrack:
        return GridTrack(0.0, px, TrackTag.Auto, TrackTag.FitContentPx)

    @staticmethod
    def fit_content_percent(pct: Float32) -> GridTrack:
        return GridTrack(0.0, pct, TrackTag.Auto, TrackTag.FitContentPercent)

    @staticmethod
    def from_min_share(min: Float32, share: Float32) -> GridTrack:
        var m = min if (min > 0.0 and min - min == 0.0) else Float32(0.0)
        if share > 0.0 and share - share == 0.0:
            return GridTrack(m, share, TrackTag.Fixed, TrackTag.Fr)
        return GridTrack.fixed(m)

    @staticmethod
    def minmax(min: GridTrack, max: GridTrack) -> GridTrack:
        var min_tag: TrackTag
        match min.min_tag:
            case TrackTag.Fixed:
                min_tag = TrackTag.Fixed
            case TrackTag.Percent:
                min_tag = TrackTag.Percent
            case TrackTag.MinContent:
                min_tag = TrackTag.MinContent
            case TrackTag.MaxContent:
                min_tag = TrackTag.MaxContent
            case TrackTag.Fr | TrackTag.Auto | TrackTag.FitContentPx | TrackTag.FitContentPercent:
                min_tag = TrackTag.Auto
        var min_val: Float32
        match min_tag:
            case TrackTag.Fixed | TrackTag.Percent:
                min_val = min.min_val
            case _:
                min_val = 0.0
        return GridTrack(min_val, max.max_val, min_tag, max.max_tag)

    def min_raw(self) -> Len:
        match self.min_tag:
            case TrackTag.Fixed:
                return Len.length(self.min_val)
            case TrackTag.Percent:
                return Len.percent(self.min_val)
            case TrackTag.MinContent:
                return Len.min_content()
            case TrackTag.MaxContent:
                return Len.max_content()
            case _:
                return Len.auto()

    def max_raw(self) -> Len:
        match self.max_tag:
            case TrackTag.Fixed:
                return Len.length(self.max_val)
            case TrackTag.Percent:
                return Len.percent(self.max_val)
            case TrackTag.Fr:
                return Len.fr(self.max_val)
            case TrackTag.MinContent:
                return Len.min_content()
            case TrackTag.MaxContent:
                return Len.max_content()
            case TrackTag.FitContentPx:
                return Len.fit_content_px(self.max_val)
            case TrackTag.FitContentPercent:
                return Len.fit_content_percent(self.max_val)
            case TrackTag.Auto:
                return Len.auto()


comptime TrackSizingFunction = GridTrack


def evenly_sized_tracks(count: Int) -> List[GridTrack]:
    var n = max(1, min(count, MAX_GRID_TRACKS))
    var out = List[GridTrack]()
    for _ in range(n):
        out.append(GridTrack.fr(1.0))
    return out^


enum AutoRepeatMode(Copyable, ImplicitlyCopyable):
    case AutoFit
    case AutoFill


enum RepetitionKind(Copyable, ImplicitlyCopyable):
    case Count
    case AutoFit
    case AutoFill


@fieldwise_init
struct RepetitionCount(Copyable, ImplicitlyCopyable):
    var kind: RepetitionKind
    var count: UInt16

    @staticmethod
    def of(n: UInt16) -> RepetitionCount:
        return RepetitionCount(RepetitionKind.Count, n)

    @staticmethod
    def auto_fit() -> RepetitionCount:
        return RepetitionCount(RepetitionKind.AutoFit, 0)

    @staticmethod
    def auto_fill() -> RepetitionCount:
        return RepetitionCount(RepetitionKind.AutoFill, 0)


@fieldwise_init
struct GridTemplateRepetition(Copyable):
    var count: RepetitionCount
    var tracks: List[GridTrack]


union GridTemplateComponent(Copyable):
    case Single(GridTrack)
    case Repeat(GridTemplateRepetition)


def repeat(count: RepetitionCount, var tracks: List[GridTrack]) -> GridTemplateComponent:
    return GridTemplateComponent.Repeat(GridTemplateRepetition(count, tracks^))


@fieldwise_init
struct AutoRepeatDef(Copyable):
    var mode: AutoRepeatMode
    var min_px: Float32
    var share: Float32


union TrackDef(Copyable):
    """`Explicit` tracks or the compact `AutoRepeat` (`repeat(auto-fit|auto-fill, minmax(min_px, share fr))`)."""

    case Explicit(List[GridTrack])
    case AutoRepeat(AutoRepeatDef)

    def explicit_len(self) -> Int:
        match self:
            case Self.Explicit(t):
                return len(t)
            case Self.AutoRepeat(_):
                return 0


@fieldwise_init
struct GridStyle(Copyable):
    """Cold grid fields. `cols`/`rows` are `None` when absent (`has_cols`/`has_rows` False)."""

    var has_cols: Bool
    var cols: TrackDef
    var has_rows: Bool
    var rows: TrackDef
    var auto_cols: List[GridTrack]
    var auto_rows: List[GridTrack]

    def __init__(out self):
        self.has_cols = False
        self.cols = TrackDef.Explicit(List[GridTrack]())
        self.has_rows = False
        self.rows = TrackDef.Explicit(List[GridTrack]())
        self.auto_cols = List[GridTrack]()
        self.auto_rows = List[GridTrack]()

    def is_empty(self) -> Bool:
        return (not self.has_cols) and (not self.has_rows) and len(self.auto_cols) == 0 and len(self.auto_rows) == 0


enum GridPlacementKind(Copyable, ImplicitlyCopyable):
    case Auto
    case Line
    case Span


@fieldwise_init
struct GridPlacement(Copyable, ImplicitlyCopyable):
    var kind: GridPlacementKind
    var value: Int32

    @staticmethod
    def auto() -> GridPlacement:
        return GridPlacement(GridPlacementKind.Auto, 0)

    @staticmethod
    def line(index: Int32) -> GridPlacement:
        return GridPlacement(GridPlacementKind.Line, index)

    @staticmethod
    def span(count: Int32) -> GridPlacement:
        return GridPlacement(GridPlacementKind.Span, count)

    def is_auto(self) -> Bool:
        match self.kind:
            case GridPlacementKind.Auto:
                return True
            case _:
                return False


def build_min_share_tracks(tracks: List[Tuple[Float32, Float32]]) -> List[GridTrack]:
    var out = List[GridTrack]()
    var n = min(len(tracks), MAX_GRID_TRACKS)
    for i in range(n):
        out.append(GridTrack.from_min_share(tracks[i][0], tracks[i][1]))
    return out^
