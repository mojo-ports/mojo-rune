# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/render.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/render.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.metal.command import (MTLCommandEncoder)
from rune_objc.metal.enums import (MTLCullMode, MTLDepthClipMode, MTLIndexType, MTLPrimitiveType, MTLTriangleFillMode, MTLVisibilityResultMode, MTLWinding)
from rune_objc.metal.resources import (MTLBuffer, MTLCounterSampleBuffer)
from rune_objc.metal.sys import (MTLRenderPipelineState)
from rune_objc.metal.types import (MTLScissorRect, MTLViewport)
from rune_objc.runtime.dispatch import (send_v)
from rune_objc.runtime.mod import (ObjcObject)


@fieldwise_init
struct MTLRenderCommandEncoder(ObjcObject):
    """Upstream `MTLRenderCommandEncoder` (derefs to `MTLCommandEncoder`: use `x.view[MTLCommandEncoder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_render_pipeline_state(self, state: MTLRenderPipelineState):
        send_v(self.ptr, "setRenderPipelineState:", state.as_ptr())

    def set_vertex_bytes(self, bytes: Int, length: UInt, index: UInt):
        send_v(self.ptr, "setVertexBytes:length:atIndex:", bytes, length, index)

    def set_vertex_buffer(self, buffer: Int, offset: UInt, index: UInt):
        send_v(self.ptr, "setVertexBuffer:offset:atIndex:", buffer, offset, index)

    def set_vertex_texture(self, texture: Int, index: UInt):
        send_v(self.ptr, "setVertexTexture:atIndex:", texture, index)

    def set_vertex_sampler_state(self, sampler: Int, index: UInt):
        send_v(self.ptr, "setVertexSamplerState:atIndex:", sampler, index)

    def set_fragment_bytes(self, bytes: Int, length: UInt, index: UInt):
        send_v(self.ptr, "setFragmentBytes:length:atIndex:", bytes, length, index)

    def set_fragment_buffer(self, buffer: Int, offset: UInt, index: UInt):
        send_v(self.ptr, "setFragmentBuffer:offset:atIndex:", buffer, offset, index)

    def set_fragment_texture(self, texture: Int, index: UInt):
        send_v(self.ptr, "setFragmentTexture:atIndex:", texture, index)

    def set_fragment_sampler_state(self, sampler: Int, index: UInt):
        send_v(self.ptr, "setFragmentSamplerState:atIndex:", sampler, index)

    def set_viewport(self, viewport: MTLViewport):
        send_v(self.ptr, "setViewport:", viewport)

    def set_scissor_rect(self, rect: MTLScissorRect):
        send_v(self.ptr, "setScissorRect:", rect)

    def set_front_facing_winding(self, winding: MTLWinding):
        send_v(self.ptr, "setFrontFacingWinding:", winding)

    def set_cull_mode(self, mode: MTLCullMode):
        send_v(self.ptr, "setCullMode:", mode)

    def set_depth_clip_mode(self, mode: MTLDepthClipMode):
        send_v(self.ptr, "setDepthClipMode:", mode)

    def set_depth_bias(self, depth_bias: Float32, slope_scale: Float32, clamp: Float32):
        send_v(self.ptr, "setDepthBias:slopeScale:clamp:", depth_bias, slope_scale, clamp)

    def set_triangle_fill_mode(self, mode: MTLTriangleFillMode):
        send_v(self.ptr, "setTriangleFillMode:", mode)

    def set_depth_stencil_state(self, state: Int):
        send_v(self.ptr, "setDepthStencilState:", state)

    def set_stencil_reference_value(self, value: UInt32):
        send_v(self.ptr, "setStencilReferenceValue:", value)

    def set_blend_color(self, red: Float32, green: Float32, blue: Float32, alpha: Float32):
        send_v(self.ptr, "setBlendColorRed:green:blue:alpha:", red, green, blue, alpha)

    def set_visibility_result_mode(self, mode: MTLVisibilityResultMode, offset: UInt):
        send_v(self.ptr, "setVisibilityResultMode:offset:", mode, offset)

    def draw_primitives(self, primitive_type: MTLPrimitiveType, vertex_start: UInt, vertex_count: UInt, instance_count: UInt, base_instance: UInt):
        send_v(self.ptr, "drawPrimitives:vertexStart:vertexCount:instanceCount:baseInstance:", primitive_type, vertex_start, vertex_count, instance_count, base_instance)

    def draw_primitives_indirect(self, primitive_type: MTLPrimitiveType, indirect_buffer: MTLBuffer, indirect_buffer_offset: UInt):
        send_v(self.ptr, "drawPrimitives:indirectBuffer:indirectBufferOffset:", primitive_type, indirect_buffer.as_ptr(), indirect_buffer_offset)

    def draw_indexed_primitives(self, primitive_type: MTLPrimitiveType, index_count: UInt, index_type: MTLIndexType, index_buffer: MTLBuffer, index_buffer_offset: UInt, instance_count: UInt, base_vertex: Int, base_instance: UInt):
        send_v(self.ptr, "drawIndexedPrimitives:indexCount:indexType:indexBuffer:indexBufferOffset:instanceCount:baseVertex:baseInstance:", primitive_type, index_count, index_type, index_buffer.as_ptr(), index_buffer_offset, instance_count, base_vertex, base_instance)

    def draw_indexed_primitives_indirect(self, primitive_type: MTLPrimitiveType, index_type: MTLIndexType, index_buffer: MTLBuffer, index_buffer_offset: UInt, indirect_buffer: MTLBuffer, indirect_buffer_offset: UInt):
        send_v(self.ptr, "drawIndexedPrimitives:indexType:indexBuffer:indexBufferOffset:indirectBuffer:indirectBufferOffset:", primitive_type, index_type, index_buffer.as_ptr(), index_buffer_offset, indirect_buffer.as_ptr(), indirect_buffer_offset)

    def sample_counters_in_buffer(self, sample_buffer: MTLCounterSampleBuffer, sample_index: UInt, barrier: Bool):
        send_v(self.ptr, "sampleCountersInBuffer:atSampleIndex:withBarrier:", sample_buffer.as_ptr(), sample_index, barrier)

    def end_encoding(self):
        """Forwarded to `MTLCommandEncoder` (upstream `Deref`)."""
        self.view[MTLCommandEncoder]().end_encoding()

