# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/pipeline.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/pipeline.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.macros import (borrowed, objc_new)
from rune_objc.metal.enums import (MTLBlendFactor, MTLBlendOperation, MTLColorWriteMask, MTLPrimitiveTopologyClass)
from rune_objc.metal.formats import (MTLPixelFormat)
from rune_objc.metal.sys import (MTLRenderPipelineColorAttachmentDescriptorArray)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject)


@fieldwise_init
struct MTLRenderPipelineDescriptor(ObjcObject):
    """Upstream `MTLRenderPipelineDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLRenderPipelineDescriptor]:
        return objc_new[MTLRenderPipelineDescriptor]("MTLRenderPipelineDescriptor")

    def set_vertex_function(self, function: Int):
        send_v(self.ptr, "setVertexFunction:", function)

    def set_fragment_function(self, function: Int):
        send_v(self.ptr, "setFragmentFunction:", function)

    def set_vertex_descriptor(self, descriptor: Int):
        send_v(self.ptr, "setVertexDescriptor:", descriptor)

    def set_raster_sample_count(self, count: UInt):
        send_v(self.ptr, "setRasterSampleCount:", count)

    def set_alpha_to_coverage_enabled(self, enabled: Bool):
        send_v(self.ptr, "setAlphaToCoverageEnabled:", enabled)

    def color_attachments(self) -> Retained[MTLRenderPipelineColorAttachmentDescriptorArray]:
        return borrowed[MTLRenderPipelineColorAttachmentDescriptorArray](send[Int](self.ptr, "colorAttachments"), "MTLRenderPipelineDescriptor.colorAttachments returned NULL")

    def set_depth_attachment_pixel_format(self, format: MTLPixelFormat):
        send_v(self.ptr, "setDepthAttachmentPixelFormat:", format)

    def set_stencil_attachment_pixel_format(self, format: MTLPixelFormat):
        send_v(self.ptr, "setStencilAttachmentPixelFormat:", format)

    def set_input_primitive_topology(self, topology: MTLPrimitiveTopologyClass):
        send_v(self.ptr, "setInputPrimitiveTopology:", topology)

    def set_binary_archives(self, archives: Int):
        send_v(self.ptr, "setBinaryArchives:", archives)


@fieldwise_init
struct MTLRenderPipelineColorAttachmentDescriptor(ObjcObject):
    """Upstream `MTLRenderPipelineColorAttachmentDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_pixel_format(self, format: MTLPixelFormat):
        send_v(self.ptr, "setPixelFormat:", format)

    def set_blending_enabled(self, enabled: Bool):
        send_v(self.ptr, "setBlendingEnabled:", enabled)

    def set_source_rgb_blend_factor(self, factor: MTLBlendFactor):
        send_v(self.ptr, "setSourceRGBBlendFactor:", factor)

    def set_destination_rgb_blend_factor(self, factor: MTLBlendFactor):
        send_v(self.ptr, "setDestinationRGBBlendFactor:", factor)

    def set_rgb_blend_operation(self, op: MTLBlendOperation):
        send_v(self.ptr, "setRgbBlendOperation:", op)

    def set_source_alpha_blend_factor(self, factor: MTLBlendFactor):
        send_v(self.ptr, "setSourceAlphaBlendFactor:", factor)

    def set_destination_alpha_blend_factor(self, factor: MTLBlendFactor):
        send_v(self.ptr, "setDestinationAlphaBlendFactor:", factor)

    def set_alpha_blend_operation(self, op: MTLBlendOperation):
        send_v(self.ptr, "setAlphaBlendOperation:", op)

    def set_write_mask(self, mask: MTLColorWriteMask):
        send_v(self.ptr, "setWriteMask:", mask)


@fieldwise_init
struct MTLComputePipelineDescriptor(ObjcObject):
    """Upstream `MTLComputePipelineDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLComputePipelineDescriptor]:
        return objc_new[MTLComputePipelineDescriptor]("MTLComputePipelineDescriptor")

    def set_compute_function(self, function: Int):
        send_v(self.ptr, "setComputeFunction:", function)

    def set_binary_archives(self, archives: Int):
        send_v(self.ptr, "setBinaryArchives:", archives)

