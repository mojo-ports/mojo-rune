# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/dpi.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Logical-point and physical-pixel geometry."""

from std.math import abs, floor, isnan
from std.memory import bitcast
from std.sys import size_of


def validate_scale_factor(scale_factor: Float64) -> Bool:
    var bits = bitcast[DType.uint64](scale_factor)
    return bits >= 0x0010_0000_0000_0000 and bits < 0x7ff0_0000_0000_0000


def pixel_from_f64[T: DType](value: Float64) -> Scalar[T]:
    comptime if T == DType.float32 or T == DType.float64:
        return value.cast[T]()
    else:
        comptime unsigned = (
            T == DType.uint8 or T == DType.uint16 or T == DType.uint32
            or T == DType.uint64
        )
        comptime value_bits = size_of[Scalar[T]]() * 8 - Int(not unsigned)
        comptime highest_bit = UInt64(1) << UInt64(value_bits - 1)
        var upper_limit = Float64(highest_bit) * 2.0
        if isnan(value):
            return Scalar[T](0)
        var magnitude = abs(value)
        var whole = floor(magnitude)
        var nearest = whole + Float64(Int(magnitude - whole >= 0.5))
        if value < 0:
            comptime if unsigned:
                return Scalar[T](0)
            else:
                if nearest >= upper_limit:
                    return (UInt64(1) << UInt64(value_bits)).cast[T]()
                return (-nearest).cast[T]()
        if nearest >= upper_limit:
            return ((highest_bit - 1) * 2 + 1).cast[T]()
        return nearest.cast[T]()


def pixel_cast[T: DType, U: DType](value: Scalar[U]) -> Scalar[T]:
    return pixel_from_f64[T](value.cast[DType.float64]())


def _check_scale(scale_factor: Float64) raises:
    if not validate_scale_factor(scale_factor):
        raise Error("invalid scale factor: " + String(scale_factor))


def _clamp_dimension(value: Float64, minimum: Float64, maximum: Float64) -> Float64:
    var above_minimum = value
    if isnan(value) or value < minimum:
        above_minimum = minimum
    if isnan(above_minimum) or above_minimum > maximum:
        return maximum
    return above_minimum


@fieldwise_init
struct LogicalPosition[T: DType](Copyable, Equatable):
    var x: Scalar[Self.T]
    var y: Scalar[Self.T]

    def __eq__(self, other: Self) -> Bool:
        return self.x == other.x and self.y == other.y

    def cast[U: DType](self) -> LogicalPosition[U]:
        return LogicalPosition[U](pixel_cast[U](self.x), pixel_cast[U](self.y))

    @staticmethod
    def from_physical[U: DType](
        value: PhysicalPosition[U], scale_factor: Float64
    ) raises -> Self:
        return value.to_logical[Self.T](scale_factor)

    def to_physical[U: DType](self, scale_factor: Float64) raises -> PhysicalPosition[U]:
        _check_scale(scale_factor)
        return PhysicalPosition[U](
            pixel_from_f64[U](self.x.cast[DType.float64]() * scale_factor),
            pixel_from_f64[U](self.y.cast[DType.float64]() * scale_factor),
        )

    def __add__(self, other: Self) -> Self:
        return Self(self.x + other.x, self.y + other.y)

    def __sub__(self, other: Self) -> Self:
        return Self(self.x - other.x, self.y - other.y)


@fieldwise_init
struct PhysicalPosition[T: DType](Copyable, Equatable):
    var x: Scalar[Self.T]
    var y: Scalar[Self.T]

    def __eq__(self, other: Self) -> Bool:
        return self.x == other.x and self.y == other.y

    def cast[U: DType](self) -> PhysicalPosition[U]:
        return PhysicalPosition[U](pixel_cast[U](self.x), pixel_cast[U](self.y))

    @staticmethod
    def from_logical[U: DType](
        value: LogicalPosition[U], scale_factor: Float64
    ) raises -> Self:
        return value.to_physical[Self.T](scale_factor)

    def to_logical[U: DType](self, scale_factor: Float64) raises -> LogicalPosition[U]:
        _check_scale(scale_factor)
        return LogicalPosition[U](
            pixel_from_f64[U](self.x.cast[DType.float64]() / scale_factor),
            pixel_from_f64[U](self.y.cast[DType.float64]() / scale_factor),
        )

    def __add__(self, other: Self) -> Self:
        return Self(self.x + other.x, self.y + other.y)

    def __sub__(self, other: Self) -> Self:
        return Self(self.x - other.x, self.y - other.y)


struct Position(Copyable, Equatable):
    var _is_logical: Bool
    var _logical: LogicalPosition[DType.float64]
    var _physical: PhysicalPosition[DType.int32]

    def __init__[T: DType](out self, value: LogicalPosition[T]):
        self._is_logical = True
        self._logical = value.cast[DType.float64]()
        self._physical = PhysicalPosition[DType.int32](0, 0)

    def __init__[T: DType](out self, value: PhysicalPosition[T]):
        self._is_logical = False
        self._logical = LogicalPosition[DType.float64](0, 0)
        self._physical = value.cast[DType.int32]()

    def __eq__(self, other: Self) -> Bool:
        if self._is_logical != other._is_logical:
            return False
        if self._is_logical:
            return self._logical == other._logical
        return self._physical == other._physical

    def to_logical[T: DType](self, scale_factor: Float64) raises -> LogicalPosition[T]:
        if self._is_logical:
            return self._logical.cast[T]()
        return self._physical.to_logical[T](scale_factor)

    def to_physical[T: DType](self, scale_factor: Float64) raises -> PhysicalPosition[T]:
        if self._is_logical:
            return self._logical.to_physical[T](scale_factor)
        return self._physical.cast[T]()


@fieldwise_init
struct LogicalSize[T: DType](Copyable, Equatable):
    var width: Scalar[Self.T]
    var height: Scalar[Self.T]

    def __eq__(self, other: Self) -> Bool:
        return self.width == other.width and self.height == other.height

    def cast[U: DType](self) -> LogicalSize[U]:
        return LogicalSize[U](pixel_cast[U](self.width), pixel_cast[U](self.height))

    @staticmethod
    def from_physical[U: DType](
        value: PhysicalSize[U], scale_factor: Float64
    ) raises -> Self:
        return value.to_logical[Self.T](scale_factor)

    def to_physical[U: DType](self, scale_factor: Float64) raises -> PhysicalSize[U]:
        _check_scale(scale_factor)
        return PhysicalSize[U](
            pixel_from_f64[U](self.width.cast[DType.float64]() * scale_factor),
            pixel_from_f64[U](self.height.cast[DType.float64]() * scale_factor),
        )


@fieldwise_init
struct PhysicalSize[T: DType](Copyable, Equatable):
    var width: Scalar[Self.T]
    var height: Scalar[Self.T]

    def __eq__(self, other: Self) -> Bool:
        return self.width == other.width and self.height == other.height

    def cast[U: DType](self) -> PhysicalSize[U]:
        return PhysicalSize[U](pixel_cast[U](self.width), pixel_cast[U](self.height))

    @staticmethod
    def from_logical[U: DType](
        value: LogicalSize[U], scale_factor: Float64
    ) raises -> Self:
        return value.to_physical[Self.T](scale_factor)

    def to_logical[U: DType](self, scale_factor: Float64) raises -> LogicalSize[U]:
        _check_scale(scale_factor)
        return LogicalSize[U](
            pixel_from_f64[U](self.width.cast[DType.float64]() / scale_factor),
            pixel_from_f64[U](self.height.cast[DType.float64]() / scale_factor),
        )

    def clamp(self, minimum: Self, maximum: Self) raises -> Self:
        if minimum.width > maximum.width or minimum.height > maximum.height:
            raise Error("invalid physical size bounds")
        return Self(
            min(max(self.width, minimum.width), maximum.width),
            min(max(self.height, minimum.height), maximum.height),
        )


struct Size(Copyable, Equatable):
    var _is_logical: Bool
    var _logical: LogicalSize[DType.float64]
    var _physical: PhysicalSize[DType.uint32]

    def __init__[T: DType](out self, value: LogicalSize[T]):
        self._is_logical = True
        self._logical = value.cast[DType.float64]()
        self._physical = PhysicalSize[DType.uint32](0, 0)

    def __init__[T: DType](out self, value: PhysicalSize[T]):
        self._is_logical = False
        self._logical = LogicalSize[DType.float64](0, 0)
        self._physical = value.cast[DType.uint32]()

    def __eq__(self, other: Self) -> Bool:
        if self._is_logical != other._is_logical:
            return False
        if self._is_logical:
            return self._logical == other._logical
        return self._physical == other._physical

    def to_logical[T: DType](self, scale_factor: Float64) raises -> LogicalSize[T]:
        if self._is_logical:
            return self._logical.cast[T]()
        return self._physical.to_logical[T](scale_factor)

    def to_physical[T: DType](self, scale_factor: Float64) raises -> PhysicalSize[T]:
        if self._is_logical:
            return self._logical.to_physical[T](scale_factor)
        return self._physical.cast[T]()

    @staticmethod
    def clamp(input: Self, minimum: Self, maximum: Self, scale_factor: Float64) raises -> Self:
        var physical = input.to_physical[DType.float64](scale_factor)
        var lower = minimum.to_physical[DType.float64](scale_factor)
        var upper = maximum.to_physical[DType.float64](scale_factor)
        return Self(PhysicalSize[DType.float64](
            _clamp_dimension(physical.width, lower.width, upper.width),
            _clamp_dimension(physical.height, lower.height, upper.height),
        ))
