# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/pass.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/pass.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
Module renamed `pass_`: `pass` is a Mojo keyword.
"""

from rune_objc.macros import (borrowed, objc_new)
from rune_objc.metal.enums import (MTLLoadAction, MTLStoreAction)
from rune_objc.metal.sys import (MTLBlitPassSampleBufferAttachmentDescriptorArray, MTLComputePassSampleBufferAttachmentDescriptorArray, MTLRenderPassColorAttachmentDescriptorArray, MTLRenderPassSampleBufferAttachmentDescriptorArray)
from rune_objc.metal.types import (MTLClearColor)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject)


@fieldwise_init
struct MTLRenderPassDescriptor(ObjcObject):
    """Upstream `MTLRenderPassDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLRenderPassDescriptor]:
        return objc_new[MTLRenderPassDescriptor]("MTLRenderPassDescriptor")

    def color_attachments(self) -> Retained[MTLRenderPassColorAttachmentDescriptorArray]:
        return borrowed[MTLRenderPassColorAttachmentDescriptorArray](send[Int](self.ptr, "colorAttachments"), "MTLRenderPassDescriptor.colorAttachments returned NULL")

    def depth_attachment(self) -> Retained[MTLRenderPassDepthAttachmentDescriptor]:
        return borrowed[MTLRenderPassDepthAttachmentDescriptor](send[Int](self.ptr, "depthAttachment"), "MTLRenderPassDescriptor.depthAttachment returned NULL")

    def stencil_attachment(self) -> Retained[MTLRenderPassStencilAttachmentDescriptor]:
        return borrowed[MTLRenderPassStencilAttachmentDescriptor](send[Int](self.ptr, "stencilAttachment"), "MTLRenderPassDescriptor.stencilAttachment returned NULL")

    def set_visibility_result_buffer(self, buffer: Int):
        send_v(self.ptr, "setVisibilityResultBuffer:", buffer)

    def sample_buffer_attachments(self) -> Retained[MTLRenderPassSampleBufferAttachmentDescriptorArray]:
        return borrowed[MTLRenderPassSampleBufferAttachmentDescriptorArray](send[Int](self.ptr, "sampleBufferAttachments"), "MTLRenderPassDescriptor.sampleBufferAttachments returned NULL")


@fieldwise_init
struct MTLRenderPassAttachmentDescriptor(ObjcObject):
    """Upstream `MTLRenderPassAttachmentDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_texture(self, texture: Int):
        send_v(self.ptr, "setTexture:", texture)

    def set_level(self, level: UInt):
        send_v(self.ptr, "setLevel:", level)

    def set_slice(self, slice: UInt):
        send_v(self.ptr, "setSlice:", slice)

    def set_depth_plane(self, depth_plane: UInt):
        send_v(self.ptr, "setDepthPlane:", depth_plane)

    def set_resolve_texture(self, texture: Int):
        send_v(self.ptr, "setResolveTexture:", texture)

    def set_load_action(self, action: MTLLoadAction):
        send_v(self.ptr, "setLoadAction:", action)

    def set_store_action(self, action: MTLStoreAction):
        send_v(self.ptr, "setStoreAction:", action)


@fieldwise_init
struct MTLRenderPassColorAttachmentDescriptor(ObjcObject):
    """Upstream `MTLRenderPassColorAttachmentDescriptor` (derefs to `MTLRenderPassAttachmentDescriptor`: use `x.view[MTLRenderPassAttachmentDescriptor]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_clear_color(self, color: MTLClearColor):
        send_v(self.ptr, "setClearColor:", color)

    def set_texture(self, texture: Int):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_texture(texture)

    def set_level(self, level: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_level(level)

    def set_slice(self, slice: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_slice(slice)

    def set_depth_plane(self, depth_plane: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_depth_plane(depth_plane)

    def set_resolve_texture(self, texture: Int):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_resolve_texture(texture)

    def set_load_action(self, action: MTLLoadAction):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_load_action(action)

    def set_store_action(self, action: MTLStoreAction):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_store_action(action)


@fieldwise_init
struct MTLRenderPassDepthAttachmentDescriptor(ObjcObject):
    """Upstream `MTLRenderPassDepthAttachmentDescriptor` (derefs to `MTLRenderPassAttachmentDescriptor`: use `x.view[MTLRenderPassAttachmentDescriptor]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_clear_depth(self, depth: Float64):
        send_v(self.ptr, "setClearDepth:", depth)

    def set_texture(self, texture: Int):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_texture(texture)

    def set_level(self, level: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_level(level)

    def set_slice(self, slice: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_slice(slice)

    def set_depth_plane(self, depth_plane: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_depth_plane(depth_plane)

    def set_resolve_texture(self, texture: Int):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_resolve_texture(texture)

    def set_load_action(self, action: MTLLoadAction):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_load_action(action)

    def set_store_action(self, action: MTLStoreAction):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_store_action(action)


@fieldwise_init
struct MTLRenderPassStencilAttachmentDescriptor(ObjcObject):
    """Upstream `MTLRenderPassStencilAttachmentDescriptor` (derefs to `MTLRenderPassAttachmentDescriptor`: use `x.view[MTLRenderPassAttachmentDescriptor]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_clear_stencil(self, stencil: UInt32):
        send_v(self.ptr, "setClearStencil:", stencil)

    def set_texture(self, texture: Int):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_texture(texture)

    def set_level(self, level: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_level(level)

    def set_slice(self, slice: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_slice(slice)

    def set_depth_plane(self, depth_plane: UInt):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_depth_plane(depth_plane)

    def set_resolve_texture(self, texture: Int):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_resolve_texture(texture)

    def set_load_action(self, action: MTLLoadAction):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_load_action(action)

    def set_store_action(self, action: MTLStoreAction):
        """Forwarded to `MTLRenderPassAttachmentDescriptor` (upstream `Deref`)."""
        self.view[MTLRenderPassAttachmentDescriptor]().set_store_action(action)


@fieldwise_init
struct MTLRenderPassSampleBufferAttachmentDescriptor(ObjcObject):
    """Upstream `MTLRenderPassSampleBufferAttachmentDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_sample_buffer(self, buffer: Int):
        send_v(self.ptr, "setSampleBuffer:", buffer)

    def set_start_of_vertex_sample_index(self, index: UInt):
        send_v(self.ptr, "setStartOfVertexSampleIndex:", index)

    def set_end_of_vertex_sample_index(self, index: UInt):
        send_v(self.ptr, "setEndOfVertexSampleIndex:", index)

    def set_start_of_fragment_sample_index(self, index: UInt):
        send_v(self.ptr, "setStartOfFragmentSampleIndex:", index)

    def set_end_of_fragment_sample_index(self, index: UInt):
        send_v(self.ptr, "setEndOfFragmentSampleIndex:", index)


@fieldwise_init
struct MTLComputePassDescriptor(ObjcObject):
    """Upstream `MTLComputePassDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLComputePassDescriptor]:
        return objc_new[MTLComputePassDescriptor]("MTLComputePassDescriptor")

    def sample_buffer_attachments(self) -> Retained[MTLComputePassSampleBufferAttachmentDescriptorArray]:
        return borrowed[MTLComputePassSampleBufferAttachmentDescriptorArray](send[Int](self.ptr, "sampleBufferAttachments"), "MTLComputePassDescriptor.sampleBufferAttachments returned NULL")


@fieldwise_init
struct MTLBlitPassDescriptor(ObjcObject):
    """Upstream `MTLBlitPassDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLBlitPassDescriptor]:
        return objc_new[MTLBlitPassDescriptor]("MTLBlitPassDescriptor")

    def sample_buffer_attachments(self) -> Retained[MTLBlitPassSampleBufferAttachmentDescriptorArray]:
        return borrowed[MTLBlitPassSampleBufferAttachmentDescriptorArray](send[Int](self.ptr, "sampleBufferAttachments"), "MTLBlitPassDescriptor.sampleBufferAttachments returned NULL")

