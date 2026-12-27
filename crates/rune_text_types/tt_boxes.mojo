# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/boxes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-flow inline slots, line widgets, and padded span boxes."""
from std.math import isfinite
from rune_core.color import Color
from rune_text_types.tt_span import SPAN_RADIUS, nonneg_pt

comptime SPAN_BOX: UInt64 = UInt64(1) << 61
comptime INLINE_BOX: UInt64 = UInt64(1) << 60
comptime CornerRadii = SIMD[DType.float32, 4]


enum InlineAlign(Copyable, ImplicitlyCopyable, Equatable):
    case Baseline
    case TextCenter
    case Middle
    case TextTop
    case TextBottom

    @staticmethod
    def default() -> InlineAlign:
        return InlineAlign.Baseline


struct InlineBox(Copyable, ImplicitlyCopyable, Equatable):
    var _width: Float32
    var _height: Float32
    var _align: InlineAlign
    var _baseline: Optional[Float32]
    var _keep_with_prev: Bool
    var _keep_with_next: Bool

    def __init__(out self, width: Float32, height: Float32):
        self._width = nonneg_pt(width)
        self._height = nonneg_pt(height)
        self._align = InlineAlign.Baseline
        self._baseline = None
        self._keep_with_prev = False
        self._keep_with_next = False

    @staticmethod
    def new(width: Float32, height: Float32) -> InlineBox:
        return InlineBox(width, height)

    def align(var self, align: InlineAlign) -> InlineBox:
        self._align = align
        return self

    def baseline(var self, points: Float32) -> InlineBox:
        self._baseline = nonneg_pt(points)
        return self

    def keep_with_prev(var self, keep: Bool) -> InlineBox:
        self._keep_with_prev = keep
        return self

    def keep_with_next(var self, keep: Bool) -> InlineBox:
        self._keep_with_next = keep
        return self

    def width(self) -> Float32:
        return self._width

    def height(self) -> Float32:
        return self._height

    def alignment(self) -> InlineAlign:
        return self._align

    def baseline_offset(self) -> Optional[Float32]:
        return self._baseline

    def keeps_with_prev(self) -> Bool:
        return self._keep_with_prev

    def keeps_with_next(self) -> Bool:
        return self._keep_with_next


@fieldwise_init
struct InlineBoxRun(Copyable, ImplicitlyCopyable, Equatable):
    var at: UInt32
    var slot: InlineBox
    var child: UInt32


union LineWidgetHeight(Copyable, ImplicitlyCopyable, Equatable):
    case Fixed(Float32)
    case Auto()

    def __eq__(self, other: Self) -> Bool:
        match self:
            case LineWidgetHeight.Fixed(height):
                match other:
                    case LineWidgetHeight.Fixed(other_height):
                        return height == other_height
                    case LineWidgetHeight.Auto():
                        return False
            case LineWidgetHeight.Auto():
                match other:
                    case LineWidgetHeight.Fixed(_):
                        return False
                    case LineWidgetHeight.Auto():
                        return True


@fieldwise_init
struct LineWidgetRun(Copyable, ImplicitlyCopyable, Equatable):
    var at: UInt32
    var height: Float32
    var child: UInt32
    var auto: Bool


struct SpanBox(Copyable, ImplicitlyCopyable, Equatable):
    var _bg: Optional[Color]
    var _pad_left: Float32
    var _pad_right: Float32
    var _pad_top: Float32
    var _pad_bottom: Float32
    var _corners: CornerRadii
    var _border: Optional[Tuple[Color, Float32]]
    var _open_start: Bool
    var _open_end: Bool

    def __init__(out self):
        self._bg = None
        self._pad_left = 0.0
        self._pad_right = 0.0
        self._pad_top = 1.0
        self._pad_bottom = 1.0
        self._corners = CornerRadii(SPAN_RADIUS)
        self._border = None
        self._open_start = False
        self._open_end = False

    @staticmethod
    def new() -> SpanBox:
        return SpanBox()

    @staticmethod
    def default() -> SpanBox:
        return SpanBox()

    def bg(var self, color: Color) -> SpanBox:
        self._bg = color
        return self

    def pad(var self, pad: Float32) -> SpanBox:
        return self.pad_x(pad, pad)

    def pad_x(var self, left: Float32, right: Float32) -> SpanBox:
        self._pad_left = nonneg_pt(left)
        self._pad_right = nonneg_pt(right)
        return self

    def pad_y(var self, top: Float32, bottom: Float32) -> SpanBox:
        self._pad_top = nonneg_pt(top)
        self._pad_bottom = nonneg_pt(bottom)
        return self

    def vpad(var self, pad: Float32) -> SpanBox:
        return self.pad_y(pad, pad)

    def radius(var self, radius: Float32) -> SpanBox:
        self._corners = CornerRadii(nonneg_pt(radius))
        return self

    def corners(var self, corners: CornerRadii) -> SpanBox:
        self._corners = CornerRadii(nonneg_pt(corners[0]), nonneg_pt(corners[1]),
                                    nonneg_pt(corners[2]), nonneg_pt(corners[3]))
        return self

    def border(var self, color: Color, width: Float32) -> SpanBox:
        if isfinite(width) and width > 0.0:
            self._border = (color, width)
        else:
            self._border = None
        return self

    def bg_color(self) -> Optional[Color]:
        return self._bg

    def pad_left(self) -> Float32:
        return self._pad_left

    def pad_right(self) -> Float32:
        return self._pad_right

    def pad_top(self) -> Float32:
        return self._pad_top

    def pad_bottom(self) -> Float32:
        return self._pad_bottom

    def corner_radii(self) -> CornerRadii:
        return self._corners

    def border_ring(self) -> Optional[Tuple[Color, Float32]]:
        return self._border

    def with_open_edges(var self, start: Bool, end: Bool) -> SpanBox:
        self._open_start = self._open_start or start
        self._open_end = self._open_end or end
        return self

    def is_open_start(self) -> Bool:
        return self._open_start

    def is_open_end(self) -> Bool:
        return self._open_end

    def has_padding(self) -> Bool:
        return self._pad_left > 0.0 or self._pad_right > 0.0

    def is_painted(self) -> Bool:
        return Bool(self._bg) or Bool(self._border)

    def has_effect(self) -> Bool:
        return self.is_painted() or self.has_padding()


@fieldwise_init
struct SpanBoxRun(Copyable, ImplicitlyCopyable, Equatable):
    var start: UInt32
    var end: UInt32
    var style: SpanBox
