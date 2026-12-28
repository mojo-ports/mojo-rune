# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/quartz_core/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `quartz_core/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.runtime.mod import (ObjcObject, cfn, global_ptr, global_value)



@fieldwise_init
struct CAAutoresizingMask(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CAAutoresizingMask(UInt32)`."""

    var value: UInt32

    comptime LayerNotSizable = CAAutoresizingMask(UInt32(0))
    comptime LayerMinXMargin = CAAutoresizingMask(UInt32(1))
    comptime LayerWidthSizable = CAAutoresizingMask(UInt32(1 << 1))
    comptime LayerMaxXMargin = CAAutoresizingMask(UInt32(1 << 2))
    comptime LayerMinYMargin = CAAutoresizingMask(UInt32(1 << 3))
    comptime LayerHeightSizable = CAAutoresizingMask(UInt32(1 << 4))
    comptime LayerMaxYMargin = CAAutoresizingMask(UInt32(1 << 5))

    @staticmethod
    def empty() -> CAAutoresizingMask:
        return CAAutoresizingMask(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CAAutoresizingMask) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CAAutoresizingMask) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CAAutoresizingMask) -> CAAutoresizingMask:
        return CAAutoresizingMask(self.value | other.value)

    def __and__(self, other: CAAutoresizingMask) -> CAAutoresizingMask:
        return CAAutoresizingMask(self.value & other.value)

    def __xor__(self, other: CAAutoresizingMask) -> CAAutoresizingMask:
        return CAAutoresizingMask(self.value ^ other.value)

    def __invert__(self) -> CAAutoresizingMask:
        return CAAutoresizingMask(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CAAutoresizingMask(", self.value, ")")

@fieldwise_init
struct CACornerMask(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CACornerMask(UInt)`."""

    var value: UInt

    comptime LayerMinXMinYCorner = CACornerMask(UInt(1))
    comptime LayerMaxXMinYCorner = CACornerMask(UInt(1 << 1))
    comptime LayerMinXMaxYCorner = CACornerMask(UInt(1 << 2))
    comptime LayerMaxXMaxYCorner = CACornerMask(UInt(1 << 3))

    @staticmethod
    def empty() -> CACornerMask:
        return CACornerMask(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CACornerMask) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CACornerMask) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CACornerMask) -> CACornerMask:
        return CACornerMask(self.value | other.value)

    def __and__(self, other: CACornerMask) -> CACornerMask:
        return CACornerMask(self.value & other.value)

    def __xor__(self, other: CACornerMask) -> CACornerMask:
        return CACornerMask(self.value ^ other.value)

    def __invert__(self) -> CACornerMask:
        return CACornerMask(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CACornerMask(", self.value, ")")


def CAFrameRateRangeDefault() -> CAFrameRateRange:
    return global_value[CAFrameRateRange]("CAFrameRateRangeDefault")


def kCAGravityCenter() -> Int:
    return global_ptr("kCAGravityCenter")


def kCAGravityTop() -> Int:
    return global_ptr("kCAGravityTop")


def kCAGravityBottom() -> Int:
    return global_ptr("kCAGravityBottom")


def kCAGravityLeft() -> Int:
    return global_ptr("kCAGravityLeft")


def kCAGravityRight() -> Int:
    return global_ptr("kCAGravityRight")


def kCAGravityTopLeft() -> Int:
    return global_ptr("kCAGravityTopLeft")


def kCAGravityTopRight() -> Int:
    return global_ptr("kCAGravityTopRight")


def kCAGravityBottomLeft() -> Int:
    return global_ptr("kCAGravityBottomLeft")


def kCAGravityBottomRight() -> Int:
    return global_ptr("kCAGravityBottomRight")


def kCAGravityResize() -> Int:
    return global_ptr("kCAGravityResize")


def kCAGravityResizeAspect() -> Int:
    return global_ptr("kCAGravityResizeAspect")


def kCAGravityResizeAspectFill() -> Int:
    return global_ptr("kCAGravityResizeAspectFill")


def kCACornerCurveCircular() -> Int:
    return global_ptr("kCACornerCurveCircular")


def kCACornerCurveContinuous() -> Int:
    return global_ptr("kCACornerCurveContinuous")


def kCAAnimationLinear() -> Int:
    return global_ptr("kCAAnimationLinear")


def kCAAnimationDiscrete() -> Int:
    return global_ptr("kCAAnimationDiscrete")


def kCAFillModeBoth() -> Int:
    return global_ptr("kCAFillModeBoth")


def kCAFillModeBackwards() -> Int:
    return global_ptr("kCAFillModeBackwards")


def kCAMediaTimingFunctionLinear() -> Int:
    return global_ptr("kCAMediaTimingFunctionLinear")


def kCATransactionAnimationDuration() -> Int:
    return global_ptr("kCATransactionAnimationDuration")


def kCATransactionDisableActions() -> Int:
    return global_ptr("kCATransactionDisableActions")


def kCATransactionAnimationTimingFunction() -> Int:
    return global_ptr("kCATransactionAnimationTimingFunction")


def kCATransactionCompletionBlock() -> Int:
    return global_ptr("kCATransactionCompletionBlock")


def CACurrentMediaTime() -> Float64:
    return cfn[def() thin abi("C") -> Float64]("CACurrentMediaTime")()


def CAFrameRateRangeMake(minimum: Float32, maximum: Float32, preferred: Float32) -> CAFrameRateRange:
    return cfn[def(Float32, Float32, Float32) thin abi("C") -> CAFrameRateRange]("CAFrameRateRangeMake")(minimum, maximum, preferred)


def CAFrameRateRangeIsEqualToRange(range: CAFrameRateRange, other: CAFrameRateRange) -> Bool:
    return cfn[def(CAFrameRateRange, CAFrameRateRange) thin abi("C") -> Bool]("CAFrameRateRangeIsEqualToRange")(range, other)



@fieldwise_init
struct CAAnimation(ObjcObject):
    """Upstream `CAAnimation`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct CAKeyframeAnimation(ObjcObject):
    """Upstream `CAKeyframeAnimation` (derefs to `CAAnimation`: use `x.view[CAAnimation]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct CAMediaTimingFunction(ObjcObject):
    """Upstream `CAMediaTimingFunction`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct CAFrameRateRange(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `CAFrameRateRange` (same field order and C layout)."""

    var minimum: Float32
    var maximum: Float32
    var preferred: Float32

    comptime DEFAULT = CAFrameRateRange(minimum=0.0, maximum=0.0, preferred=0.0)

    def __eq__(self, other: Self) -> Bool:
        return self.minimum == other.minimum and self.maximum == other.maximum and self.preferred == other.preferred

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("CAFrameRateRange(")
        writer.write("minimum=", self.minimum)
        writer.write(", maximum=", self.maximum)
        writer.write(", preferred=", self.preferred)
        writer.write(")")

    @staticmethod
    def new(minimum: Float32, maximum: Float32, preferred: Float32) -> Self:
        return CAFrameRateRange(minimum=minimum, maximum=maximum, preferred=preferred)


def current_media_time() -> Float64:
    return CACurrentMediaTime()

