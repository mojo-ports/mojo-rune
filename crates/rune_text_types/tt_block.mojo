# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/block.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Paragraph block attributes and resolved code block spacing."""

from std.math import ceil, isfinite, isnan
from std.memory import bitcast
from rune_libm.libm_bits import roundf

comptime MAX_LIST_LEVEL = UInt8(3)
comptime MAX_HEADING_LEVEL = UInt8(6)


def _heading_level(level: UInt8) -> UInt8:
    return min(max(level, UInt8(1)), MAX_HEADING_LEVEL)


def _minimum(value: Float32, minimum: Float32) -> Float32:
    # Rust f32::max returns the numeric operand for NaN.
    if isnan(value) or value < minimum:
        return minimum
    return value


def _hash_float(value: Float32) -> UInt32:
    return UInt32(0) if value == 0 else bitcast[DType.uint32](value)


trait BlockHasher:
    def write_isize(mut self, value: Int): ...
    def write_u8(mut self, value: UInt8): ...
    def write_u32(mut self, value: UInt32): ...


union Block(Copyable, ImplicitlyCopyable):
    case Paragraph()
    case Bullet(UInt8)
    case Numbered(UInt8)
    case Quote()
    case Code()
    case Heading(UInt8)
    case Rule()

    @staticmethod
    def default() -> Block:
        return Block.Paragraph()

    def _hash_discriminant(self) -> Int:
        match self:
            case Block.Paragraph():
                return 0
            case Block.Bullet(_):
                return 1
            case Block.Numbered(_):
                return 2
            case Block.Quote():
                return 3
            case Block.Code():
                return 4
            case Block.Heading(_):
                return 5
            case Block.Rule():
                return 6

    def _level(self) -> UInt8:
        match self:
            case Block.Bullet(level):
                return level
            case Block.Numbered(level):
                return level
            case Block.Heading(level):
                return level
            case _:
                return 0

    def __eq__(self, other: Block) -> Bool:
        return self.same_kind(other) and self._level() == other._level()

    def __ne__(self, other: Block) -> Bool:
        return not (self == other)

    def is_list(self) -> Bool:
        return Bool(self.list_level())

    def list_level(self) -> Optional[UInt8]:
        match self:
            case Block.Bullet(level):
                return level
            case Block.Numbered(level):
                return level
            case _:
                return None

    def is_heading(self) -> Bool:
        return Bool(self.heading_level())

    def heading_level(self) -> Optional[UInt8]:
        match self:
            case Block.Heading(level):
                return _heading_level(level)
            case _:
                return None

    def is_rule(self) -> Bool:
        match self:
            case Block.Rule():
                return True
            case _:
                return False

    def with_level(self, level: UInt8) -> Block:
        var clamped = min(level, MAX_LIST_LEVEL)
        match self:
            case Block.Bullet(_):
                return Block.Bullet(clamped)
            case Block.Numbered(_):
                return Block.Numbered(clamped)
            case _:
                return self

    def normalize(self) -> Block:
        if self.is_heading():
            return Block.Heading(_heading_level(self._level()))
        return self.with_level(self._level())

    def same_kind(self, other: Block) -> Bool:
        return self.kind_bit() == other.kind_bit()

    def kind_bit(self) -> UInt16:
        match self:
            case Block.Paragraph():
                return 1 << 0
            case Block.Bullet(_):
                return 1 << 1
            case Block.Numbered(_):
                return 1 << 2
            case Block.Quote():
                return 1 << 3
            case Block.Code():
                return 1 << 4
            case Block.Heading(level):
                return UInt16(1) << UInt16(4 + _heading_level(level))
            case Block.Rule():
                return 1 << 11

    def hash_into[H: BlockHasher](self, mut hasher: H):
        hasher.write_isize(self._hash_discriminant())
        if self.is_list() or self.is_heading():
            hasher.write_u8(self._level())

    def heading_size(self, base_size: Float32) -> Optional[Float32]:
        if not self.is_heading():
            return None
        var level = _heading_level(self._level())
        var scale: Float32 = 0.92
        if level == 1:
            scale = 1.5
        elif level == 2:
            scale = 1.3
        elif level == 3:
            scale = 1.15
        elif level == 4:
            scale = 1.05
        elif level == 5:
            scale = 1.0
        return _minimum(roundf(base_size * scale), 1.0)

    def indent_pt(self, font_size: Float32) -> Float32:
        if self.is_list():
            var unit = _minimum(roundf(font_size * 1.45), 18.0)
            return unit * (Float32(min(self._level(), MAX_LIST_LEVEL)) + 1.0)
        match self:
            case Block.Quote():
                return _minimum(roundf(font_size * 1.1), 14.0)
            case Block.Code():
                return _minimum(roundf(font_size * 0.75), 10.0)
            case _:
                return 0.0

    def pad_px(self, font_size: Float32, scale: Float32) -> SIMD[DType.float32, 2]:
        var indent = roundf(self.indent_pt(font_size) * scale)
        return SIMD[DType.float32, 2](indent, indent if self == Block.Code() else Float32(0.0))

    def pad_px_with(self, font_size: Float32, scale: Float32, code: CodeBlockLayout, digits: UInt8) -> SIMD[DType.float32, 2]:
        if self == Block.Code():
            var geometry = code.line_geometry(font_size, scale, digits)
            return SIMD[DType.float32, 2](geometry.text_x, geometry.right_pad)
        return self.pad_px(font_size, scale)


@fieldwise_init
struct CodeLineGeometry(Copyable, ImplicitlyCopyable):
    var text_x: Float32
    var right_pad: Float32
    var number_right_x: Float32
    var divider_x: Optional[Float32]

    def __eq__(self, other: CodeLineGeometry) -> Bool:
        return (
            self.text_x == other.text_x
            and self.right_pad == other.right_pad
            and self.number_right_x == other.number_right_x
            and self.divider_x == other.divider_x
        )

    def __ne__(self, other: CodeLineGeometry) -> Bool:
        return not (self == other)


@fieldwise_init
struct CodeBlockLayout(Copyable, ImplicitlyCopyable):
    var pad_x: Optional[Float32]
    var pad_y: Optional[Float32]
    var margin_y: Float32
    var line_numbers: Bool
    var digits_override: UInt8

    @staticmethod
    def default() -> CodeBlockLayout:
        return CodeBlockLayout(None, None, 0.0, False, 0)

    def __eq__(self, other: CodeBlockLayout) -> Bool:
        return (
            self.pad_x == other.pad_x
            and self.pad_y == other.pad_y
            and self.margin_y == other.margin_y
            and self.line_numbers == other.line_numbers
            and self.digits_override == other.digits_override
        )

    def __ne__(self, other: CodeBlockLayout) -> Bool:
        return not (self == other)

    def is_default(self) -> Bool:
        return not self.pad_x and not self.pad_y and self.margin_y == 0.0 and not self.line_numbers

    def has_vertical_spacing(self) -> Bool:
        return self.pad_y.or_else(0.0) > 0.0 or self.margin_y > 0.0

    def with_digits(self, digits: UInt8) -> CodeBlockLayout:
        var result = self
        result.digits_override = digits
        return result

    def layout_pad_y_px(self, scale: Float32) -> Float32:
        var pt = self.pad_y.or_else(0.0)
        return roundf(pt * scale) if isfinite(pt) and pt > 0.0 else Float32(0.0)

    def margin_y_px(self, scale: Float32) -> Float32:
        var pt = self.margin_y
        return roundf(pt * scale) if isfinite(pt) and pt > 0.0 else Float32(0.0)

    def paint_pad_y_px(self, scale: Float32, tk: Float32) -> Float32:
        var pt = self.pad_y.or_else(2.0)
        if not isfinite(pt) or pt < 0.0:
            pt = 0.0
        return roundf(pt * scale) if tk == 1.0 else pt * scale * tk

    def line_geometry(self, font_size: Float32, scale: Float32, digits: UInt8) -> CodeLineGeometry:
        var pad_x_pt = Block.Code().indent_pt(font_size)
        if self.pad_x:
            pad_x_pt = self.pad_x.value()
            if not isfinite(pad_x_pt) or pad_x_pt < 0.0:
                pad_x_pt = 0.0
        var pad_x_px = roundf(pad_x_pt * scale)
        if not self.line_numbers:
            return CodeLineGeometry(pad_x_px, pad_x_px, 0.0, None)
        var digit_columns = Float32(max(digits, UInt8(2)))
        var number_width = ceil(digit_columns * font_size * 0.65)
        var gap_left = _minimum(roundf(font_size * 0.5), 6.0)
        var gap_right = _minimum(roundf(font_size * 0.65), 8.0)
        var number_right = roundf((pad_x_pt + number_width) * scale)
        var divider = roundf((pad_x_pt + number_width + gap_left) * scale)
        var text_x = roundf((pad_x_pt + number_width + gap_left + 1.0 + gap_right) * scale)
        return CodeLineGeometry(text_x, pad_x_px, number_right, divider)

    def pad_x_bits(self) -> Optional[UInt32]:
        if self.pad_x:
            return _hash_float(self.pad_x.value())
        return None

    def hash_bits[H: BlockHasher](self, mut hasher: H):
        var x = self.pad_x_bits()
        hasher.write_isize(Int(Bool(x)))
        if x:
            hasher.write_u32(x.value())
        hasher.write_isize(Int(Bool(self.pad_y)))
        if self.pad_y:
            hasher.write_u32(_hash_float(self.pad_y.value()))
        hasher.write_u32(_hash_float(self.margin_y))
        hasher.write_u8(UInt8(self.line_numbers))
        hasher.write_u8(self.digits_override)


def code_digits_for_count(line_count: UInt) -> UInt8:
    var remaining = line_count
    var digits = UInt8(1)
    while remaining >= 10:
        remaining //= 10
        digits += 1
    return max(digits, UInt8(2))


def code_run_digits(blocks: Span[Block, _], index: UInt) -> UInt8:
    if index >= UInt(len(blocks)) or blocks[Int(index)] != Block.Code():
        return code_digits_for_count(1)
    var start = Int(index)
    while start > 0 and blocks[start - 1] == Block.Code():
        start -= 1
    var end = Int(index) + 1
    while end < len(blocks) and blocks[end] == Block.Code():
        end += 1
    return code_digits_for_count(UInt(end - start))
