# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""




comptime MTLCounterErrorValue = UInt64(~0)
comptime MTLCounterDontSample = UInt(UInt.max)
comptime MTLResourceCPUCacheModeShift = UInt(0)
comptime MTLResourceCPUCacheModeMask = UInt(0xf)
comptime MTLResourceStorageModeShift = UInt(4)
comptime MTLResourceStorageModeMask = UInt(0xf << MTLResourceStorageModeShift)
comptime MTLResourceHazardTrackingModeShift = UInt(8)
comptime MTLResourceHazardTrackingModeMask = UInt(0x3 << MTLResourceHazardTrackingModeShift)
comptime MTLCommandBufferHandler = Int  # *mut Block<dyn Fn(NonNull<MTLCommandBuffer>)>
comptime MTLDrawablePresentedHandler = Int  # *mut Block<dyn Fn(NonNull<MTLDrawable>)>


@fieldwise_init
struct MTLOrigin(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLOrigin` (same field order and C layout)."""

    var x: UInt
    var y: UInt
    var z: UInt

    def __eq__(self, other: Self) -> Bool:
        return self.x == other.x and self.y == other.y and self.z == other.z

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLOrigin(")
        writer.write("x=", self.x)
        writer.write(", y=", self.y)
        writer.write(", z=", self.z)
        writer.write(")")

    @staticmethod
    def new(x: UInt, y: UInt, z: UInt) -> Self:
        return MTLOrigin(x=x, y=y, z=z)


@fieldwise_init
struct MTLSize(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLSize` (same field order and C layout)."""

    var width: UInt
    var height: UInt
    var depth: UInt

    def __eq__(self, other: Self) -> Bool:
        return self.width == other.width and self.height == other.height and self.depth == other.depth

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLSize(")
        writer.write("width=", self.width)
        writer.write(", height=", self.height)
        writer.write(", depth=", self.depth)
        writer.write(")")

    @staticmethod
    def new(width: UInt, height: UInt, depth: UInt) -> Self:
        return MTLSize(width=width, height=height, depth=depth)


@fieldwise_init
struct MTLRegion(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLRegion` (same field order and C layout)."""

    var origin: MTLOrigin
    var size: MTLSize

    def __eq__(self, other: Self) -> Bool:
        return self.origin == other.origin and self.size == other.size

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLRegion(")
        writer.write("origin=", self.origin)
        writer.write(", size=", self.size)
        writer.write(")")

    @staticmethod
    def new(origin: MTLOrigin, size: MTLSize) -> Self:
        return MTLRegion(origin=origin, size=size)

    @staticmethod
    def new_2d(x: UInt, y: UInt, width: UInt, height: UInt) -> Self:
        return MTLRegion(origin=MTLOrigin(x, y, 0), size=MTLSize(width, height, 1))


@fieldwise_init
struct MTLClearColor(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLClearColor` (same field order and C layout)."""

    var red: Float64
    var green: Float64
    var blue: Float64
    var alpha: Float64

    def __eq__(self, other: Self) -> Bool:
        return self.red == other.red and self.green == other.green and self.blue == other.blue and self.alpha == other.alpha

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLClearColor(")
        writer.write("red=", self.red)
        writer.write(", green=", self.green)
        writer.write(", blue=", self.blue)
        writer.write(", alpha=", self.alpha)
        writer.write(")")

    @staticmethod
    def new(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Self:
        return MTLClearColor(red=red, green=green, blue=blue, alpha=alpha)


@fieldwise_init
struct MTLViewport(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLViewport` (same field order and C layout)."""

    var originX: Float64
    var originY: Float64
    var width: Float64
    var height: Float64
    var znear: Float64
    var zfar: Float64

    def __eq__(self, other: Self) -> Bool:
        return self.originX == other.originX and self.originY == other.originY and self.width == other.width and self.height == other.height and self.znear == other.znear and self.zfar == other.zfar

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLViewport(")
        writer.write("originX=", self.originX)
        writer.write(", originY=", self.originY)
        writer.write(", width=", self.width)
        writer.write(", height=", self.height)
        writer.write(", znear=", self.znear)
        writer.write(", zfar=", self.zfar)
        writer.write(")")


@fieldwise_init
struct MTLScissorRect(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLScissorRect` (same field order and C layout)."""

    var x: UInt
    var y: UInt
    var width: UInt
    var height: UInt

    def __eq__(self, other: Self) -> Bool:
        return self.x == other.x and self.y == other.y and self.width == other.width and self.height == other.height

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLScissorRect(")
        writer.write("x=", self.x)
        writer.write(", y=", self.y)
        writer.write(", width=", self.width)
        writer.write(", height=", self.height)
        writer.write(")")


@fieldwise_init
struct MTLCounterResultTimestamp(ImplicitlyCopyable, Movable, Equatable, Writable):
    """Upstream `#[repr(C)]` `MTLCounterResultTimestamp` (same field order and C layout)."""

    var timestamp: UInt64

    def __eq__(self, other: Self) -> Bool:
        return self.timestamp == other.timestamp

    def __ne__(self, other: Self) -> Bool:
        return not self == other

    def write_to[W: Writer](self, mut writer: W):
        writer.write("MTLCounterResultTimestamp(")
        writer.write("timestamp=", self.timestamp)
        writer.write(")")

