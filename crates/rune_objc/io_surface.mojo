# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/io_surface.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `io_surface.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.values import (CFDictionary)
from rune_objc.runtime.mod import (RefType, cfn, global_ptr)


comptime IOSurfaceID = UInt32
comptime OSType = UInt32
comptime KernReturn = Int32

@fieldwise_init
struct IOSurfaceLockOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `IOSurfaceLockOptions(UInt32)`."""

    var value: UInt32

    comptime ReadOnly = IOSurfaceLockOptions(UInt32(0x1))
    comptime AvoidSync = IOSurfaceLockOptions(UInt32(0x2))

    @staticmethod
    def empty() -> IOSurfaceLockOptions:
        return IOSurfaceLockOptions(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: IOSurfaceLockOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: IOSurfaceLockOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: IOSurfaceLockOptions) -> IOSurfaceLockOptions:
        return IOSurfaceLockOptions(self.value | other.value)

    def __and__(self, other: IOSurfaceLockOptions) -> IOSurfaceLockOptions:
        return IOSurfaceLockOptions(self.value & other.value)

    def __xor__(self, other: IOSurfaceLockOptions) -> IOSurfaceLockOptions:
        return IOSurfaceLockOptions(self.value ^ other.value)

    def __invert__(self) -> IOSurfaceLockOptions:
        return IOSurfaceLockOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("IOSurfaceLockOptions(", self.value, ")")

@fieldwise_init
struct IOSurfacePurgeabilityState(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `IOSurfacePurgeabilityState(UInt32)`."""

    var value: UInt32

    comptime PurgeableNonVolatile = IOSurfacePurgeabilityState(UInt32(0))
    comptime PurgeableVolatile = IOSurfacePurgeabilityState(UInt32(1))
    comptime PurgeableEmpty = IOSurfacePurgeabilityState(UInt32(2))
    comptime PurgeableKeepCurrent = IOSurfacePurgeabilityState(UInt32(3))

    @staticmethod
    def empty() -> IOSurfacePurgeabilityState:
        return IOSurfacePurgeabilityState(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: IOSurfacePurgeabilityState) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: IOSurfacePurgeabilityState) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: IOSurfacePurgeabilityState) -> IOSurfacePurgeabilityState:
        return IOSurfacePurgeabilityState(self.value | other.value)

    def __and__(self, other: IOSurfacePurgeabilityState) -> IOSurfacePurgeabilityState:
        return IOSurfacePurgeabilityState(self.value & other.value)

    def __xor__(self, other: IOSurfacePurgeabilityState) -> IOSurfacePurgeabilityState:
        return IOSurfacePurgeabilityState(self.value ^ other.value)

    def __invert__(self) -> IOSurfacePurgeabilityState:
        return IOSurfacePurgeabilityState(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("IOSurfacePurgeabilityState(", self.value, ")")
comptime IOSurfaceRef = Int  # *const IOSurface


def kIOSurfaceAllocSize() -> Int:
    return global_ptr("kIOSurfaceAllocSize")


def kIOSurfaceWidth() -> Int:
    return global_ptr("kIOSurfaceWidth")


def kIOSurfaceHeight() -> Int:
    return global_ptr("kIOSurfaceHeight")


def kIOSurfaceBytesPerRow() -> Int:
    return global_ptr("kIOSurfaceBytesPerRow")


def kIOSurfaceBytesPerElement() -> Int:
    return global_ptr("kIOSurfaceBytesPerElement")


def kIOSurfaceElementWidth() -> Int:
    return global_ptr("kIOSurfaceElementWidth")


def kIOSurfaceElementHeight() -> Int:
    return global_ptr("kIOSurfaceElementHeight")


def kIOSurfaceOffset() -> Int:
    return global_ptr("kIOSurfaceOffset")


def kIOSurfacePlaneInfo() -> Int:
    return global_ptr("kIOSurfacePlaneInfo")


def kIOSurfacePlaneWidth() -> Int:
    return global_ptr("kIOSurfacePlaneWidth")


def kIOSurfacePlaneHeight() -> Int:
    return global_ptr("kIOSurfacePlaneHeight")


def kIOSurfacePlaneBytesPerRow() -> Int:
    return global_ptr("kIOSurfacePlaneBytesPerRow")


def kIOSurfacePlaneOffset() -> Int:
    return global_ptr("kIOSurfacePlaneOffset")


def kIOSurfacePlaneSize() -> Int:
    return global_ptr("kIOSurfacePlaneSize")


def kIOSurfacePlaneBytesPerElement() -> Int:
    return global_ptr("kIOSurfacePlaneBytesPerElement")


def kIOSurfacePlaneElementWidth() -> Int:
    return global_ptr("kIOSurfacePlaneElementWidth")


def kIOSurfacePlaneElementHeight() -> Int:
    return global_ptr("kIOSurfacePlaneElementHeight")


def kIOSurfaceCacheMode() -> Int:
    return global_ptr("kIOSurfaceCacheMode")


def kIOSurfaceIsGlobal() -> Int:
    return global_ptr("kIOSurfaceIsGlobal")


def kIOSurfacePixelFormat() -> Int:
    return global_ptr("kIOSurfacePixelFormat")


def kIOSurfaceName() -> Int:
    return global_ptr("kIOSurfaceName")


def IOSurfaceGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("IOSurfaceGetTypeID")()


def IOSurfaceCreate(properties: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("IOSurfaceCreate")(properties)


def IOSurfaceLookup(csid: UInt32) -> Int:
    return cfn[def(UInt32) thin abi("C") -> Int]("IOSurfaceLookup")(csid)


def IOSurfaceGetID(buffer: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("IOSurfaceGetID")(buffer)


def IOSurfaceLock(buffer: Int, options: IOSurfaceLockOptions, seed: Int) -> KernReturn:
    return cfn[def(Int, IOSurfaceLockOptions, Int) thin abi("C") -> KernReturn]("IOSurfaceLock")(buffer, options, seed)


def IOSurfaceUnlock(buffer: Int, options: IOSurfaceLockOptions, seed: Int) -> KernReturn:
    return cfn[def(Int, IOSurfaceLockOptions, Int) thin abi("C") -> KernReturn]("IOSurfaceUnlock")(buffer, options, seed)


def IOSurfaceGetAllocSize(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetAllocSize")(buffer)


def IOSurfaceGetWidth(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetWidth")(buffer)


def IOSurfaceGetHeight(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetHeight")(buffer)


def IOSurfaceGetBytesPerElement(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetBytesPerElement")(buffer)


def IOSurfaceGetBytesPerRow(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetBytesPerRow")(buffer)


def IOSurfaceGetBaseAddress(buffer: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("IOSurfaceGetBaseAddress")(buffer)


def IOSurfaceGetElementWidth(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetElementWidth")(buffer)


def IOSurfaceGetElementHeight(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetElementHeight")(buffer)


def IOSurfaceGetPixelFormat(buffer: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("IOSurfaceGetPixelFormat")(buffer)


def IOSurfaceGetSeed(buffer: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("IOSurfaceGetSeed")(buffer)


def IOSurfaceGetPlaneCount(buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("IOSurfaceGetPlaneCount")(buffer)


def IOSurfaceGetWidthOfPlane(buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("IOSurfaceGetWidthOfPlane")(buffer, plane_index)


def IOSurfaceGetHeightOfPlane(buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("IOSurfaceGetHeightOfPlane")(buffer, plane_index)


def IOSurfaceGetBytesPerElementOfPlane(buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("IOSurfaceGetBytesPerElementOfPlane")(buffer, plane_index)


def IOSurfaceGetBytesPerRowOfPlane(buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("IOSurfaceGetBytesPerRowOfPlane")(buffer, plane_index)


def IOSurfaceGetElementWidthOfPlane(buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("IOSurfaceGetElementWidthOfPlane")(buffer, plane_index)


def IOSurfaceGetElementHeightOfPlane(buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("IOSurfaceGetElementHeightOfPlane")(buffer, plane_index)


def IOSurfaceGetBaseAddressOfPlane(buffer: Int, plane_index: UInt) -> Int:
    return cfn[def(Int, UInt) thin abi("C") -> Int]("IOSurfaceGetBaseAddressOfPlane")(buffer, plane_index)


def IOSurfaceIncrementUseCount(buffer: Int):
    cfn[def(Int) thin abi("C") -> None]("IOSurfaceIncrementUseCount")(buffer)


def IOSurfaceDecrementUseCount(buffer: Int):
    cfn[def(Int) thin abi("C") -> None]("IOSurfaceDecrementUseCount")(buffer)


def IOSurfaceGetUseCount(buffer: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("IOSurfaceGetUseCount")(buffer)


def IOSurfaceIsInUse(buffer: Int) -> UInt8:
    return cfn[def(Int) thin abi("C") -> UInt8]("IOSurfaceIsInUse")(buffer)


def IOSurfaceSetPurgeable(buffer: Int, new_state: UInt32, old_state: Int) -> KernReturn:
    return cfn[def(Int, UInt32, Int) thin abi("C") -> KernReturn]("IOSurfaceSetPurgeable")(buffer, new_state, old_state)



@fieldwise_init
struct IOSurface(RefType):
    """Upstream `IOSurface`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return IOSurfaceGetTypeID()

    @staticmethod
    def create(properties: CFDictionary) -> Optional[CfRef[IOSurface]]:
        return CfRef[IOSurface].from_create_rule(IOSurfaceCreate(properties.as_ptr()))

    @staticmethod
    def lookup(id: UInt32) -> Optional[CfRef[IOSurface]]:
        return CfRef[IOSurface].from_create_rule(IOSurfaceLookup(id))

    def id(self) -> UInt32:
        return IOSurfaceGetID(self.ptr)

    def lock(self, options: IOSurfaceLockOptions, seed: Int) -> KernReturn:
        return IOSurfaceLock(self.ptr, options, seed)

    def unlock(self, options: IOSurfaceLockOptions, seed: Int) -> KernReturn:
        return IOSurfaceUnlock(self.ptr, options, seed)

    def alloc_size(self) -> UInt:
        return IOSurfaceGetAllocSize(self.ptr)

    def width(self) -> UInt:
        return IOSurfaceGetWidth(self.ptr)

    def height(self) -> UInt:
        return IOSurfaceGetHeight(self.ptr)

    def bytes_per_element(self) -> UInt:
        return IOSurfaceGetBytesPerElement(self.ptr)

    def bytes_per_row(self) -> UInt:
        return IOSurfaceGetBytesPerRow(self.ptr)

    def base_address(self) -> Int:
        return IOSurfaceGetBaseAddress(self.ptr)

    def pixel_format(self) -> UInt32:
        return IOSurfaceGetPixelFormat(self.ptr)

    def seed(self) -> UInt32:
        return IOSurfaceGetSeed(self.ptr)

    def plane_count(self) -> UInt:
        return IOSurfaceGetPlaneCount(self.ptr)

    def width_of_plane(self, plane_index: UInt) -> UInt:
        return IOSurfaceGetWidthOfPlane(self.ptr, plane_index)

    def height_of_plane(self, plane_index: UInt) -> UInt:
        return IOSurfaceGetHeightOfPlane(self.ptr, plane_index)

    def bytes_per_element_of_plane(self, plane_index: UInt) -> UInt:
        return IOSurfaceGetBytesPerElementOfPlane(self.ptr, plane_index)

    def bytes_per_row_of_plane(self, plane_index: UInt) -> UInt:
        return IOSurfaceGetBytesPerRowOfPlane(self.ptr, plane_index)

    def base_address_of_plane(self, plane_index: UInt) -> Int:
        return IOSurfaceGetBaseAddressOfPlane(self.ptr, plane_index)

    def increment_use_count(self):
        IOSurfaceIncrementUseCount(self.ptr)

    def decrement_use_count(self):
        IOSurfaceDecrementUseCount(self.ptr)

    def use_count(self) -> Int32:
        return IOSurfaceGetUseCount(self.ptr)

    def is_in_use(self) -> Bool:
        return IOSurfaceIsInUse(self.ptr) != 0

    def set_purgeable(self, new_state: UInt32, old_state: Int) -> KernReturn:
        """`old_state` is a `UInt32*` or 0 (upstream `Option<&mut u32>`)."""
        return IOSurfaceSetPurgeable(self.ptr, new_state, old_state)

