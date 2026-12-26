# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/engine_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Engine-facing text alignment, metrics, feature and inline-box types."""
from std.math import isfinite

comptime ByteTag = SIMD[DType.uint8, 4]


enum Alignment(Copyable, ImplicitlyCopyable, Equatable):
    case Start
    case End
    case Left
    case Center
    case Right
    case Justify

    @staticmethod
    def default() -> Alignment:
        return Alignment.Start


@fieldwise_init
struct AlignmentOptions(Copyable, ImplicitlyCopyable):
    var align_when_overflowing: Bool
    var last_line_alignment: Optional[Alignment]

    @staticmethod
    def default() -> AlignmentOptions:
        return AlignmentOptions(False, None)


enum BaseDirection(Copyable, ImplicitlyCopyable, Equatable):
    case Auto
    case Ltr
    case Rtl

    @staticmethod
    def default() -> BaseDirection:
        return BaseDirection.Auto


@fieldwise_init
struct BidiLevel(Copyable, ImplicitlyCopyable, Equatable):
    var value: UInt8

    @staticmethod
    def default() -> BidiLevel:
        return BidiLevel(0)

    @staticmethod
    def MAX() -> BidiLevel:
        return BidiLevel(125)

    @staticmethod
    def new(level: UInt8) -> BidiLevel:
        return BidiLevel(level)

    def to_u8(self) -> UInt8:
        return self.value

    def is_ltr(self) -> Bool:
        return (self.value & 1) == 0

    def is_rtl(self) -> Bool:
        return (self.value & 1) != 0


@fieldwise_init
struct BoundingBox(Copyable, ImplicitlyCopyable):
    var x0: Float32
    var y0: Float32
    var x1: Float32
    var y1: Float32

    @staticmethod
    def default() -> BoundingBox:
        return BoundingBox(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def new(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> BoundingBox:
        return BoundingBox(x0, y0, x1, y1)

    def width(self) -> Float32:
        return self.x1 - self.x0

    def height(self) -> Float32:
        return self.y1 - self.y0


enum BreakReason(Copyable, ImplicitlyCopyable, Equatable):
    case NoBreak
    case Regular
    case Explicit
    case Emergency

    @staticmethod
    def default() -> BreakReason:
        return BreakReason.NoBreak

    @staticmethod
    def from_bits(bits: UInt8) -> BreakReason:
        match bits & 0b11:
            case 1:
                return BreakReason.Regular
            case 2:
                return BreakReason.Explicit
            case 3:
                return BreakReason.Emergency
            case _:
                return BreakReason.NoBreak


@fieldwise_init
struct Feature(Copyable, ImplicitlyCopyable):
    """OpenType feature tag and value."""
    var tag: ByteTag
    var value: UInt16

    @staticmethod
    def new(tag: ByteTag, value: UInt16) -> Feature:
        return Feature(tag, value)


@fieldwise_init
struct Variation(Copyable, ImplicitlyCopyable):
    """OpenType variable-font axis tag and user-space coordinate."""
    var tag: ByteTag
    var value: Float32

    @staticmethod
    def new(tag: ByteTag, value: Float32) -> Variation:
        return Variation(tag, value)


enum AlignmentBaseline(Copyable, ImplicitlyCopyable, Equatable):
    case Baseline
    case TextTop
    case TextBottom
    case Middle

    @staticmethod
    def default() -> AlignmentBaseline:
        return AlignmentBaseline.Baseline


union BaselineShift(Copyable, ImplicitlyCopyable):
    case Zero()
    case Length(Float32)
    case Sub()
    case Super()
    case Top()
    case Bottom()

    @staticmethod
    def default() -> BaselineShift:
        return BaselineShift.Zero()


@fieldwise_init
struct VerticalAlign(Copyable, ImplicitlyCopyable):
    var alignment: AlignmentBaseline
    var shift: BaselineShift

    @staticmethod
    def default() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.Baseline, BaselineShift.Zero())

    @staticmethod
    def baseline() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.Baseline, BaselineShift.Zero())

    @staticmethod
    def middle() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.Middle, BaselineShift.Zero())

    @staticmethod
    def text_top() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.TextTop, BaselineShift.Zero())

    @staticmethod
    def text_bottom() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.TextBottom, BaselineShift.Zero())

    @staticmethod
    def top() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.Baseline, BaselineShift.Top())

    @staticmethod
    def bottom() -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.Baseline, BaselineShift.Bottom())

    @staticmethod
    def length(px: Float32) -> VerticalAlign:
        return VerticalAlign(AlignmentBaseline.Baseline, BaselineShift.Length(px))

    def is_line_relative(self) -> Bool:
        match self.shift:
            case BaselineShift.Top():
                return True
            case BaselineShift.Bottom():
                return True
            case _:
                return False


@fieldwise_init
struct FontMetrics(Copyable, ImplicitlyCopyable):
    var ascent: Float32
    var descent: Float32
    var leading: Float32
    var underline_offset: Float32
    var underline_size: Float32
    var strikethrough_offset: Float32
    var strikethrough_size: Float32
    var cap_height: Optional[Float32]
    var x_height: Optional[Float32]

    @staticmethod
    def default() -> FontMetrics:
        return FontMetrics(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, None, None)

    @staticmethod
    def fallback(font_size: Float32) -> FontMetrics:
        return FontMetrics(font_size * 0.8, font_size * 0.2, 0.0, 0.0, 0.0, 0.0, 0.0, None, None)


union LineHeight(Copyable):
    case FontSizeRelative(Float32)
    case Absolute(Float32)
    case MetricsRelative(Float32)

    @staticmethod
    def default() -> LineHeight:
        return LineHeight.MetricsRelative(1.0)

    def resolve(self, font_size: Float32, metrics: FontMetrics, quantize: Bool) -> Float32:
        match self:
            case LineHeight.Absolute(px):
                return px
            case LineHeight.FontSizeRelative(factor):
                return factor * font_size
            case LineHeight.MetricsRelative(factor):
                var height: Float32
                if quantize:
                    height = _round_away(metrics.ascent) + _round_away(metrics.descent) + _round_away(metrics.leading)
                else:
                    height = metrics.ascent + metrics.descent + metrics.leading
                return height * factor


enum InlineBoxKind(Copyable, ImplicitlyCopyable, Equatable):
    case InFlow
    case OutOfFlow

    @staticmethod
    def default() -> InlineBoxKind:
        return InlineBoxKind.InFlow


@fieldwise_init
struct InlineBox(Copyable, ImplicitlyCopyable):
    """Atomic inline box anchored at a UTF-8 byte offset in a paragraph."""
    var id: UInt64
    var index: Int
    var width: Float32
    var height: Float32
    var baseline: Optional[Float32]
    var kind: InlineBoxKind
    var vertical_align: VerticalAlign
    var keep_with_prev: Bool
    var keep_with_next: Bool
    var transparent_break: Bool

    @staticmethod
    def new(id: UInt64, index: Int, width: Float32, height: Float32) -> InlineBox:
        return InlineBox(
            id,
            index,
            width,
            height,
            None,
            InlineBoxKind.InFlow,
            VerticalAlign.default(),
            False,
            False,
            False,
        )

    def is_transparent_overlay(self) -> Bool:
        return (
            self.kind == InlineBoxKind.InFlow
            and self.transparent_break
            and self.width == 0.0
        )


@always_inline
def _round_away(x: Float32) -> Float32:
    """Rust `f32::round`: nearest integer, exact ties away from zero."""
    if not isfinite(x):
        return x
    if x == 0.0 or abs(x) >= Float32(2147483648.0):
        return x
    var a = abs(x)
    var n = Float32(Int(a))
    if a - n >= 0.5:
        n += 1.0
    if x < 0.0:
        return -n
    return n
