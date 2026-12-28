# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/state.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/state.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.macros import (borrowed, objc_new)
from rune_objc.metal.enums import (MTLCompareFunction, MTLSamplerAddressMode, MTLSamplerBorderColor, MTLSamplerMinMagFilter, MTLSamplerMipFilter, MTLStencilOperation, MTLVertexStepFunction)
from rune_objc.metal.formats import (MTLVertexFormat)
from rune_objc.metal.sys import (MTLVertexAttributeDescriptorArray, MTLVertexBufferLayoutDescriptorArray)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject)


@fieldwise_init
struct MTLDepthStencilDescriptor(ObjcObject):
    """Upstream `MTLDepthStencilDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLDepthStencilDescriptor]:
        return objc_new[MTLDepthStencilDescriptor]("MTLDepthStencilDescriptor")

    def set_depth_compare_function(self, func: MTLCompareFunction):
        send_v(self.ptr, "setDepthCompareFunction:", func)

    def set_depth_write_enabled(self, enabled: Bool):
        send_v(self.ptr, "setDepthWriteEnabled:", enabled)

    def set_front_face_stencil(self, stencil: Int):
        send_v(self.ptr, "setFrontFaceStencil:", stencil)

    def set_back_face_stencil(self, stencil: Int):
        send_v(self.ptr, "setBackFaceStencil:", stencil)


@fieldwise_init
struct MTLStencilDescriptor(ObjcObject):
    """Upstream `MTLStencilDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLStencilDescriptor]:
        return objc_new[MTLStencilDescriptor]("MTLStencilDescriptor")

    def set_stencil_compare_function(self, func: MTLCompareFunction):
        send_v(self.ptr, "setStencilCompareFunction:", func)

    def set_stencil_failure_operation(self, op: MTLStencilOperation):
        send_v(self.ptr, "setStencilFailureOperation:", op)

    def set_depth_failure_operation(self, op: MTLStencilOperation):
        send_v(self.ptr, "setDepthFailureOperation:", op)

    def set_depth_stencil_pass_operation(self, op: MTLStencilOperation):
        send_v(self.ptr, "setDepthStencilPassOperation:", op)

    def set_read_mask(self, mask: UInt32):
        send_v(self.ptr, "setReadMask:", mask)

    def set_write_mask(self, mask: UInt32):
        send_v(self.ptr, "setWriteMask:", mask)


@fieldwise_init
struct MTLSamplerDescriptor(ObjcObject):
    """Upstream `MTLSamplerDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLSamplerDescriptor]:
        return objc_new[MTLSamplerDescriptor]("MTLSamplerDescriptor")

    def set_min_filter(self, filter: MTLSamplerMinMagFilter):
        send_v(self.ptr, "setMinFilter:", filter)

    def set_mag_filter(self, filter: MTLSamplerMinMagFilter):
        send_v(self.ptr, "setMagFilter:", filter)

    def set_mip_filter(self, filter: MTLSamplerMipFilter):
        send_v(self.ptr, "setMipFilter:", filter)

    def set_max_anisotropy(self, max_anisotropy: UInt):
        send_v(self.ptr, "setMaxAnisotropy:", max_anisotropy)

    def set_s_address_mode(self, mode: MTLSamplerAddressMode):
        send_v(self.ptr, "setSAddressMode:", mode)

    def set_t_address_mode(self, mode: MTLSamplerAddressMode):
        send_v(self.ptr, "setTAddressMode:", mode)

    def set_r_address_mode(self, mode: MTLSamplerAddressMode):
        send_v(self.ptr, "setRAddressMode:", mode)

    def set_border_color(self, color: MTLSamplerBorderColor):
        send_v(self.ptr, "setBorderColor:", color)

    def set_lod_min_clamp(self, clamp: Float32):
        send_v(self.ptr, "setLodMinClamp:", clamp)

    def set_lod_max_clamp(self, clamp: Float32):
        send_v(self.ptr, "setLodMaxClamp:", clamp)

    def set_compare_function(self, func: MTLCompareFunction):
        send_v(self.ptr, "setCompareFunction:", func)

    def set_support_argument_buffers(self, support: Bool):
        send_v(self.ptr, "setSupportArgumentBuffers:", support)


@fieldwise_init
struct MTLVertexDescriptor(ObjcObject):
    """Upstream `MTLVertexDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLVertexDescriptor]:
        return objc_new[MTLVertexDescriptor]("MTLVertexDescriptor")

    def layouts(self) -> Retained[MTLVertexBufferLayoutDescriptorArray]:
        return borrowed[MTLVertexBufferLayoutDescriptorArray](send[Int](self.ptr, "layouts"), "MTLVertexDescriptor.layouts returned NULL")

    def attributes(self) -> Retained[MTLVertexAttributeDescriptorArray]:
        return borrowed[MTLVertexAttributeDescriptorArray](send[Int](self.ptr, "attributes"), "MTLVertexDescriptor.attributes returned NULL")


@fieldwise_init
struct MTLVertexBufferLayoutDescriptor(ObjcObject):
    """Upstream `MTLVertexBufferLayoutDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_stride(self, stride: UInt):
        send_v(self.ptr, "setStride:", stride)

    def set_step_function(self, func: MTLVertexStepFunction):
        send_v(self.ptr, "setStepFunction:", func)

    def set_step_rate(self, rate: UInt):
        send_v(self.ptr, "setStepRate:", rate)


@fieldwise_init
struct MTLVertexAttributeDescriptor(ObjcObject):
    """Upstream `MTLVertexAttributeDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_format(self, format: MTLVertexFormat):
        send_v(self.ptr, "setFormat:", format)

    def set_offset(self, offset: UInt):
        send_v(self.ptr, "setOffset:", offset)

    def set_buffer_index(self, index: UInt):
        send_v(self.ptr, "setBufferIndex:", index)

