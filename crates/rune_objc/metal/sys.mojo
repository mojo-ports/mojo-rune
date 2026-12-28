# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.values import (CFArray)
from rune_objc.macros import (maybe_owned)
from rune_objc.metal.device import (MTLDevice)
from rune_objc.retained import (Retained)
from rune_objc.runtime.mod import (ObjcObject, cfn, expect, global_ptr)


def MTLCommonCounterSetTimestamp() -> Int:
    return global_ptr("MTLCommonCounterSetTimestamp")


def MTLCommonCounterSetStageUtilization() -> Int:
    return global_ptr("MTLCommonCounterSetStageUtilization")


def MTLCommonCounterSetStatistic() -> Int:
    return global_ptr("MTLCommonCounterSetStatistic")


def MTLCreateSystemDefaultDevice() -> Int:
    return cfn[def() thin abi("C") -> Int]("MTLCreateSystemDefaultDevice")()


def MTLCopyAllDevices() -> Int:
    return cfn[def() thin abi("C") -> Int]("MTLCopyAllDevices")()



@fieldwise_init
struct MTLSamplerState(ObjcObject):
    """Upstream `MTLSamplerState`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLRenderPipelineState(ObjcObject):
    """Upstream `MTLRenderPipelineState`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLRenderPipelineColorAttachmentDescriptorArray(ObjcObject):
    """Upstream `MTLRenderPipelineColorAttachmentDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLComputePipelineState(ObjcObject):
    """Upstream `MTLComputePipelineState`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLRenderPassColorAttachmentDescriptorArray(ObjcObject):
    """Upstream `MTLRenderPassColorAttachmentDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLRenderPassSampleBufferAttachmentDescriptorArray(ObjcObject):
    """Upstream `MTLRenderPassSampleBufferAttachmentDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLComputePassSampleBufferAttachmentDescriptor(ObjcObject):
    """Upstream `MTLComputePassSampleBufferAttachmentDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLComputePassSampleBufferAttachmentDescriptorArray(ObjcObject):
    """Upstream `MTLComputePassSampleBufferAttachmentDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLBlitPassSampleBufferAttachmentDescriptor(ObjcObject):
    """Upstream `MTLBlitPassSampleBufferAttachmentDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLBlitPassSampleBufferAttachmentDescriptorArray(ObjcObject):
    """Upstream `MTLBlitPassSampleBufferAttachmentDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLDepthStencilState(ObjcObject):
    """Upstream `MTLDepthStencilState`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLVertexBufferLayoutDescriptorArray(ObjcObject):
    """Upstream `MTLVertexBufferLayoutDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct MTLVertexAttributeDescriptorArray(ObjcObject):
    """Upstream `MTLVertexAttributeDescriptorArray`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


def create_system_default_device() -> Optional[Retained[MTLDevice]]:
    """`MTLCreateSystemDefaultDevice` (+1 retained or null)."""
    return maybe_owned[MTLDevice](MTLCreateSystemDefaultDevice())


def copy_all_devices() -> CfRef[CFArray]:
    """`MTLCopyAllDevices` (macOS path of upstream)."""
    return expect(CfRef[CFArray].from_create_rule(MTLCopyAllDevices()), "MTLCopyAllDevices returned NULL")

