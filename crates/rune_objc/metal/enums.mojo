# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/enums.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/enums.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.sys import (Boolean)
from rune_objc.metal.types import (MTLResourceHazardTrackingModeShift, MTLResourceStorageModeShift)



@fieldwise_init
struct MTLIndexType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLIndexType(UInt)`."""

    var value: UInt

    comptime UInt16 = MTLIndexType(UInt(0))
    comptime UInt32 = MTLIndexType(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLIndexType(", self.value, ")")

@fieldwise_init
struct MTLBlitOption(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `MTLBlitOption(UInt)`."""

    var value: UInt

    comptime None_ = MTLBlitOption(UInt(0))
    comptime DepthFromDepthStencil = MTLBlitOption(UInt(1))
    comptime StencilFromDepthStencil = MTLBlitOption(UInt(1 << 1))
    comptime RowLinearPVRTC = MTLBlitOption(UInt(1 << 2))

    @staticmethod
    def empty() -> MTLBlitOption:
        return MTLBlitOption(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: MTLBlitOption) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: MTLBlitOption) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: MTLBlitOption) -> MTLBlitOption:
        return MTLBlitOption(self.value | other.value)

    def __and__(self, other: MTLBlitOption) -> MTLBlitOption:
        return MTLBlitOption(self.value & other.value)

    def __xor__(self, other: MTLBlitOption) -> MTLBlitOption:
        return MTLBlitOption(self.value ^ other.value)

    def __invert__(self) -> MTLBlitOption:
        return MTLBlitOption(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLBlitOption(", self.value, ")")

@fieldwise_init
struct MTLCommandBufferStatus(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLCommandBufferStatus(UInt)`."""

    var value: UInt

    comptime NotEnqueued = MTLCommandBufferStatus(UInt(0))
    comptime Enqueued = MTLCommandBufferStatus(UInt(1))
    comptime Committed = MTLCommandBufferStatus(UInt(2))
    comptime Scheduled = MTLCommandBufferStatus(UInt(3))
    comptime Completed = MTLCommandBufferStatus(UInt(4))
    comptime Error = MTLCommandBufferStatus(UInt(5))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLCommandBufferStatus(", self.value, ")")

@fieldwise_init
struct MTLCounterSampleBufferError(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLCounterSampleBufferError(Int)`."""

    var value: Int

    comptime OutOfMemory = MTLCounterSampleBufferError(Int(0))
    comptime Invalid = MTLCounterSampleBufferError(Int(1))
    comptime Internal = MTLCounterSampleBufferError(Int(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLCounterSampleBufferError(", self.value, ")")

@fieldwise_init
struct MTLCompareFunction(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLCompareFunction(UInt)`."""

    var value: UInt

    comptime Never = MTLCompareFunction(UInt(0))
    comptime Less = MTLCompareFunction(UInt(1))
    comptime Equal = MTLCompareFunction(UInt(2))
    comptime LessEqual = MTLCompareFunction(UInt(3))
    comptime Greater = MTLCompareFunction(UInt(4))
    comptime NotEqual = MTLCompareFunction(UInt(5))
    comptime GreaterEqual = MTLCompareFunction(UInt(6))
    comptime Always = MTLCompareFunction(UInt(7))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLCompareFunction(", self.value, ")")

@fieldwise_init
struct MTLStencilOperation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLStencilOperation(UInt)`."""

    var value: UInt

    comptime Keep = MTLStencilOperation(UInt(0))
    comptime Zero = MTLStencilOperation(UInt(1))
    comptime Replace = MTLStencilOperation(UInt(2))
    comptime IncrementClamp = MTLStencilOperation(UInt(3))
    comptime DecrementClamp = MTLStencilOperation(UInt(4))
    comptime Invert = MTLStencilOperation(UInt(5))
    comptime IncrementWrap = MTLStencilOperation(UInt(6))
    comptime DecrementWrap = MTLStencilOperation(UInt(7))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLStencilOperation(", self.value, ")")

@fieldwise_init
struct MTLGPUFamily(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLGPUFamily(Int)`."""

    var value: Int

    comptime Apple1 = MTLGPUFamily(Int(1001))
    comptime Apple2 = MTLGPUFamily(Int(1002))
    comptime Apple3 = MTLGPUFamily(Int(1003))
    comptime Apple4 = MTLGPUFamily(Int(1004))
    comptime Apple5 = MTLGPUFamily(Int(1005))
    comptime Apple6 = MTLGPUFamily(Int(1006))
    comptime Apple7 = MTLGPUFamily(Int(1007))
    comptime Apple8 = MTLGPUFamily(Int(1008))
    comptime Apple9 = MTLGPUFamily(Int(1009))
    comptime Apple10 = MTLGPUFamily(Int(1010))
    comptime Mac1 = MTLGPUFamily(Int(2001))
    comptime Mac2 = MTLGPUFamily(Int(2002))
    comptime Common1 = MTLGPUFamily(Int(3001))
    comptime Common2 = MTLGPUFamily(Int(3002))
    comptime Common3 = MTLGPUFamily(Int(3003))
    comptime MacCatalyst1 = MTLGPUFamily(Int(4001))
    comptime MacCatalyst2 = MTLGPUFamily(Int(4002))
    comptime Metal3 = MTLGPUFamily(Int(5001))
    comptime Metal4 = MTLGPUFamily(Int(5002))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLGPUFamily(", self.value, ")")

@fieldwise_init
struct MTLPipelineOption(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `MTLPipelineOption(UInt)`."""

    var value: UInt

    comptime None_ = MTLPipelineOption(UInt(0))
    comptime ArgumentInfo = MTLPipelineOption(UInt(1))
    comptime BindingInfo = MTLPipelineOption(UInt(1))
    comptime BufferTypeInfo = MTLPipelineOption(UInt(1 << 1))
    comptime FailOnBinaryArchiveMiss = MTLPipelineOption(UInt(1 << 2))

    @staticmethod
    def empty() -> MTLPipelineOption:
        return MTLPipelineOption(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: MTLPipelineOption) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: MTLPipelineOption) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: MTLPipelineOption) -> MTLPipelineOption:
        return MTLPipelineOption(self.value | other.value)

    def __and__(self, other: MTLPipelineOption) -> MTLPipelineOption:
        return MTLPipelineOption(self.value & other.value)

    def __xor__(self, other: MTLPipelineOption) -> MTLPipelineOption:
        return MTLPipelineOption(self.value ^ other.value)

    def __invert__(self) -> MTLPipelineOption:
        return MTLPipelineOption(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLPipelineOption(", self.value, ")")

@fieldwise_init
struct MTLArgumentBuffersTier(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLArgumentBuffersTier(UInt)`."""

    var value: UInt

    comptime Tier1 = MTLArgumentBuffersTier(UInt(0))
    comptime Tier2 = MTLArgumentBuffersTier(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLArgumentBuffersTier(", self.value, ")")

@fieldwise_init
struct MTLCounterSamplingPoint(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLCounterSamplingPoint(UInt)`."""

    var value: UInt

    comptime AtStageBoundary = MTLCounterSamplingPoint(UInt(0))
    comptime AtDrawBoundary = MTLCounterSamplingPoint(UInt(1))
    comptime AtDispatchBoundary = MTLCounterSamplingPoint(UInt(2))
    comptime AtTileDispatchBoundary = MTLCounterSamplingPoint(UInt(3))
    comptime AtBlitBoundary = MTLCounterSamplingPoint(UInt(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLCounterSamplingPoint(", self.value, ")")

@fieldwise_init
struct MTLLanguageVersion(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLLanguageVersion(UInt)`."""

    var value: UInt

    comptime Version1_0 = MTLLanguageVersion(UInt(1 << 16))
    comptime Version1_1 = MTLLanguageVersion(UInt((1 << 16) + 1))
    comptime Version1_2 = MTLLanguageVersion(UInt((1 << 16) + 2))
    comptime Version2_0 = MTLLanguageVersion(UInt(2 << 16))
    comptime Version2_1 = MTLLanguageVersion(UInt((2 << 16) + 1))
    comptime Version2_2 = MTLLanguageVersion(UInt((2 << 16) + 2))
    comptime Version2_3 = MTLLanguageVersion(UInt((2 << 16) + 3))
    comptime Version2_4 = MTLLanguageVersion(UInt((2 << 16) + 4))
    comptime Version3_0 = MTLLanguageVersion(UInt(3 << 16))
    comptime Version3_1 = MTLLanguageVersion(UInt((3 << 16) + 1))
    comptime Version3_2 = MTLLanguageVersion(UInt((3 << 16) + 2))
    comptime Version4_0 = MTLLanguageVersion(UInt(4 << 16))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLLanguageVersion(", self.value, ")")

@fieldwise_init
struct MTLPrimitiveType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLPrimitiveType(UInt)`."""

    var value: UInt

    comptime Point = MTLPrimitiveType(UInt(0))
    comptime Line = MTLPrimitiveType(UInt(1))
    comptime LineStrip = MTLPrimitiveType(UInt(2))
    comptime Triangle = MTLPrimitiveType(UInt(3))
    comptime TriangleStrip = MTLPrimitiveType(UInt(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLPrimitiveType(", self.value, ")")

@fieldwise_init
struct MTLVisibilityResultMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLVisibilityResultMode(UInt)`."""

    var value: UInt

    comptime Disabled = MTLVisibilityResultMode(UInt(0))
    comptime Boolean = MTLVisibilityResultMode(UInt(1))
    comptime Counting = MTLVisibilityResultMode(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLVisibilityResultMode(", self.value, ")")

@fieldwise_init
struct MTLCullMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLCullMode(UInt)`."""

    var value: UInt

    comptime None_ = MTLCullMode(UInt(0))
    comptime Front = MTLCullMode(UInt(1))
    comptime Back = MTLCullMode(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLCullMode(", self.value, ")")

@fieldwise_init
struct MTLWinding(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLWinding(UInt)`."""

    var value: UInt

    comptime Clockwise = MTLWinding(UInt(0))
    comptime CounterClockwise = MTLWinding(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLWinding(", self.value, ")")

@fieldwise_init
struct MTLDepthClipMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLDepthClipMode(UInt)`."""

    var value: UInt

    comptime Clip = MTLDepthClipMode(UInt(0))
    comptime Clamp = MTLDepthClipMode(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLDepthClipMode(", self.value, ")")

@fieldwise_init
struct MTLTriangleFillMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLTriangleFillMode(UInt)`."""

    var value: UInt

    comptime Fill = MTLTriangleFillMode(UInt(0))
    comptime Lines = MTLTriangleFillMode(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLTriangleFillMode(", self.value, ")")

@fieldwise_init
struct MTLLoadAction(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLLoadAction(UInt)`."""

    var value: UInt

    comptime DontCare = MTLLoadAction(UInt(0))
    comptime Load = MTLLoadAction(UInt(1))
    comptime Clear = MTLLoadAction(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLLoadAction(", self.value, ")")

@fieldwise_init
struct MTLStoreAction(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLStoreAction(UInt)`."""

    var value: UInt

    comptime DontCare = MTLStoreAction(UInt(0))
    comptime Store = MTLStoreAction(UInt(1))
    comptime MultisampleResolve = MTLStoreAction(UInt(2))
    comptime StoreAndMultisampleResolve = MTLStoreAction(UInt(3))
    comptime Unknown = MTLStoreAction(UInt(4))
    comptime CustomSampleDepthStore = MTLStoreAction(UInt(5))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLStoreAction(", self.value, ")")

@fieldwise_init
struct MTLBlendFactor(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLBlendFactor(UInt)`."""

    var value: UInt

    comptime Zero = MTLBlendFactor(UInt(0))
    comptime One = MTLBlendFactor(UInt(1))
    comptime SourceColor = MTLBlendFactor(UInt(2))
    comptime OneMinusSourceColor = MTLBlendFactor(UInt(3))
    comptime SourceAlpha = MTLBlendFactor(UInt(4))
    comptime OneMinusSourceAlpha = MTLBlendFactor(UInt(5))
    comptime DestinationColor = MTLBlendFactor(UInt(6))
    comptime OneMinusDestinationColor = MTLBlendFactor(UInt(7))
    comptime DestinationAlpha = MTLBlendFactor(UInt(8))
    comptime OneMinusDestinationAlpha = MTLBlendFactor(UInt(9))
    comptime SourceAlphaSaturated = MTLBlendFactor(UInt(10))
    comptime BlendColor = MTLBlendFactor(UInt(11))
    comptime OneMinusBlendColor = MTLBlendFactor(UInt(12))
    comptime BlendAlpha = MTLBlendFactor(UInt(13))
    comptime OneMinusBlendAlpha = MTLBlendFactor(UInt(14))
    comptime Source1Color = MTLBlendFactor(UInt(15))
    comptime OneMinusSource1Color = MTLBlendFactor(UInt(16))
    comptime Source1Alpha = MTLBlendFactor(UInt(17))
    comptime OneMinusSource1Alpha = MTLBlendFactor(UInt(18))
    comptime Unspecialized = MTLBlendFactor(UInt(19))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLBlendFactor(", self.value, ")")

@fieldwise_init
struct MTLBlendOperation(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLBlendOperation(UInt)`."""

    var value: UInt

    comptime Add = MTLBlendOperation(UInt(0))
    comptime Subtract = MTLBlendOperation(UInt(1))
    comptime ReverseSubtract = MTLBlendOperation(UInt(2))
    comptime Min = MTLBlendOperation(UInt(3))
    comptime Max = MTLBlendOperation(UInt(4))
    comptime Unspecialized = MTLBlendOperation(UInt(5))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLBlendOperation(", self.value, ")")

@fieldwise_init
struct MTLColorWriteMask(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `MTLColorWriteMask(UInt)`."""

    var value: UInt

    comptime None_ = MTLColorWriteMask(UInt(0))
    comptime Alpha = MTLColorWriteMask(UInt(1))
    comptime Blue = MTLColorWriteMask(UInt(1 << 1))
    comptime Green = MTLColorWriteMask(UInt(1 << 2))
    comptime Red = MTLColorWriteMask(UInt(1 << 3))
    comptime All = MTLColorWriteMask(UInt(0xf))
    comptime Unspecialized = MTLColorWriteMask(UInt(0x10))

    @staticmethod
    def empty() -> MTLColorWriteMask:
        return MTLColorWriteMask(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: MTLColorWriteMask) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: MTLColorWriteMask) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: MTLColorWriteMask) -> MTLColorWriteMask:
        return MTLColorWriteMask(self.value | other.value)

    def __and__(self, other: MTLColorWriteMask) -> MTLColorWriteMask:
        return MTLColorWriteMask(self.value & other.value)

    def __xor__(self, other: MTLColorWriteMask) -> MTLColorWriteMask:
        return MTLColorWriteMask(self.value ^ other.value)

    def __invert__(self) -> MTLColorWriteMask:
        return MTLColorWriteMask(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLColorWriteMask(", self.value, ")")

@fieldwise_init
struct MTLPrimitiveTopologyClass(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLPrimitiveTopologyClass(UInt)`."""

    var value: UInt

    comptime Unspecified = MTLPrimitiveTopologyClass(UInt(0))
    comptime Point = MTLPrimitiveTopologyClass(UInt(1))
    comptime Line = MTLPrimitiveTopologyClass(UInt(2))
    comptime Triangle = MTLPrimitiveTopologyClass(UInt(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLPrimitiveTopologyClass(", self.value, ")")

@fieldwise_init
struct MTLPurgeableState(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLPurgeableState(UInt)`."""

    var value: UInt

    comptime KeepCurrent = MTLPurgeableState(UInt(1))
    comptime NonVolatile = MTLPurgeableState(UInt(2))
    comptime Volatile = MTLPurgeableState(UInt(3))
    comptime Empty = MTLPurgeableState(UInt(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLPurgeableState(", self.value, ")")

@fieldwise_init
struct MTLCPUCacheMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLCPUCacheMode(UInt)`."""

    var value: UInt

    comptime DefaultCache = MTLCPUCacheMode(UInt(0))
    comptime WriteCombined = MTLCPUCacheMode(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLCPUCacheMode(", self.value, ")")

@fieldwise_init
struct MTLStorageMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLStorageMode(UInt)`."""

    var value: UInt

    comptime Shared = MTLStorageMode(UInt(0))
    comptime Managed = MTLStorageMode(UInt(1))
    comptime Private = MTLStorageMode(UInt(2))
    comptime Memoryless = MTLStorageMode(UInt(3))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLStorageMode(", self.value, ")")

@fieldwise_init
struct MTLHazardTrackingMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLHazardTrackingMode(UInt)`."""

    var value: UInt

    comptime Default = MTLHazardTrackingMode(UInt(0))
    comptime Untracked = MTLHazardTrackingMode(UInt(1))
    comptime Tracked = MTLHazardTrackingMode(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLHazardTrackingMode(", self.value, ")")

@fieldwise_init
struct MTLResourceOptions(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `MTLResourceOptions(UInt)`."""

    var value: UInt

    comptime CPUCacheModeDefaultCache = MTLResourceOptions(UInt(0))
    comptime CPUCacheModeWriteCombined = MTLResourceOptions(UInt(1))
    comptime StorageModeShared = MTLResourceOptions(UInt(0))
    comptime StorageModeManaged = MTLResourceOptions(UInt(MTLStorageMode.Managed.value << MTLResourceStorageModeShift))
    comptime StorageModePrivate = MTLResourceOptions(UInt(MTLStorageMode.Private.value << MTLResourceStorageModeShift))
    comptime StorageModeMemoryless = MTLResourceOptions(UInt(MTLStorageMode.Memoryless.value << MTLResourceStorageModeShift))
    comptime HazardTrackingModeDefault = MTLResourceOptions(UInt(0))
    comptime HazardTrackingModeUntracked = MTLResourceOptions(UInt(MTLHazardTrackingMode.Untracked.value << MTLResourceHazardTrackingModeShift))
    comptime HazardTrackingModeTracked = MTLResourceOptions(UInt(MTLHazardTrackingMode.Tracked.value << MTLResourceHazardTrackingModeShift))
    comptime OptionCPUCacheModeDefault = MTLResourceOptions(UInt(0))
    comptime OptionCPUCacheModeWriteCombined = MTLResourceOptions(UInt(1))

    @staticmethod
    def empty() -> MTLResourceOptions:
        return MTLResourceOptions(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: MTLResourceOptions) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: MTLResourceOptions) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: MTLResourceOptions) -> MTLResourceOptions:
        return MTLResourceOptions(self.value | other.value)

    def __and__(self, other: MTLResourceOptions) -> MTLResourceOptions:
        return MTLResourceOptions(self.value & other.value)

    def __xor__(self, other: MTLResourceOptions) -> MTLResourceOptions:
        return MTLResourceOptions(self.value ^ other.value)

    def __invert__(self) -> MTLResourceOptions:
        return MTLResourceOptions(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLResourceOptions(", self.value, ")")

@fieldwise_init
struct MTLSamplerMinMagFilter(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLSamplerMinMagFilter(UInt)`."""

    var value: UInt

    comptime Nearest = MTLSamplerMinMagFilter(UInt(0))
    comptime Linear = MTLSamplerMinMagFilter(UInt(1))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLSamplerMinMagFilter(", self.value, ")")

@fieldwise_init
struct MTLSamplerMipFilter(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLSamplerMipFilter(UInt)`."""

    var value: UInt

    comptime NotMipmapped = MTLSamplerMipFilter(UInt(0))
    comptime Nearest = MTLSamplerMipFilter(UInt(1))
    comptime Linear = MTLSamplerMipFilter(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLSamplerMipFilter(", self.value, ")")

@fieldwise_init
struct MTLSamplerAddressMode(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLSamplerAddressMode(UInt)`."""

    var value: UInt

    comptime ClampToEdge = MTLSamplerAddressMode(UInt(0))
    comptime MirrorClampToEdge = MTLSamplerAddressMode(UInt(1))
    comptime Repeat = MTLSamplerAddressMode(UInt(2))
    comptime MirrorRepeat = MTLSamplerAddressMode(UInt(3))
    comptime ClampToZero = MTLSamplerAddressMode(UInt(4))
    comptime ClampToBorderColor = MTLSamplerAddressMode(UInt(5))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLSamplerAddressMode(", self.value, ")")

@fieldwise_init
struct MTLSamplerBorderColor(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLSamplerBorderColor(UInt)`."""

    var value: UInt

    comptime TransparentBlack = MTLSamplerBorderColor(UInt(0))
    comptime OpaqueBlack = MTLSamplerBorderColor(UInt(1))
    comptime OpaqueWhite = MTLSamplerBorderColor(UInt(2))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLSamplerBorderColor(", self.value, ")")

@fieldwise_init
struct MTLTextureType(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLTextureType(UInt)`."""

    var value: UInt

    comptime Type1D = MTLTextureType(UInt(0))
    comptime Type1DArray = MTLTextureType(UInt(1))
    comptime Type2D = MTLTextureType(UInt(2))
    comptime Type2DArray = MTLTextureType(UInt(3))
    comptime Type2DMultisample = MTLTextureType(UInt(4))
    comptime TypeCube = MTLTextureType(UInt(5))
    comptime TypeCubeArray = MTLTextureType(UInt(6))
    comptime Type3D = MTLTextureType(UInt(7))
    comptime Type2DMultisampleArray = MTLTextureType(UInt(8))
    comptime TypeTextureBuffer = MTLTextureType(UInt(9))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLTextureType(", self.value, ")")

@fieldwise_init
struct MTLTextureUsage(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `MTLTextureUsage(UInt)`."""

    var value: UInt

    comptime Unknown = MTLTextureUsage(UInt(0))
    comptime ShaderRead = MTLTextureUsage(UInt(0x1))
    comptime ShaderWrite = MTLTextureUsage(UInt(0x2))
    comptime RenderTarget = MTLTextureUsage(UInt(0x4))
    comptime PixelFormatView = MTLTextureUsage(UInt(0x10))
    comptime ShaderAtomic = MTLTextureUsage(UInt(0x20))

    @staticmethod
    def empty() -> MTLTextureUsage:
        return MTLTextureUsage(0)

    def bits(self) -> UInt:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: MTLTextureUsage) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: MTLTextureUsage) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: MTLTextureUsage) -> MTLTextureUsage:
        return MTLTextureUsage(self.value | other.value)

    def __and__(self, other: MTLTextureUsage) -> MTLTextureUsage:
        return MTLTextureUsage(self.value & other.value)

    def __xor__(self, other: MTLTextureUsage) -> MTLTextureUsage:
        return MTLTextureUsage(self.value ^ other.value)

    def __invert__(self) -> MTLTextureUsage:
        return MTLTextureUsage(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLTextureUsage(", self.value, ")")

@fieldwise_init
struct MTLVertexStepFunction(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `MTLVertexStepFunction(UInt)`."""

    var value: UInt

    comptime Constant = MTLVertexStepFunction(UInt(0))
    comptime PerVertex = MTLVertexStepFunction(UInt(1))
    comptime PerInstance = MTLVertexStepFunction(UInt(2))
    comptime PerPatch = MTLVertexStepFunction(UInt(3))
    comptime PerPatchControlPoint = MTLVertexStepFunction(UInt(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("MTLVertexStepFunction(", self.value, ")")

