# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/command.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/command.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.macros import (maybe_borrowed)
from rune_objc.metal.blit import (MTLBlitCommandEncoder)
from rune_objc.metal.compute import (MTLComputeCommandEncoder)
from rune_objc.metal.device import (MTLDevice)
from rune_objc.metal.enums import (MTLCommandBufferStatus)
from rune_objc.metal.pass_ import (MTLBlitPassDescriptor, MTLComputePassDescriptor, MTLRenderPassDescriptor)
from rune_objc.metal.render import (MTLRenderCommandEncoder)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, ObjcObject)


@fieldwise_init
struct MTLCommandQueue(ObjcObject):
    """Upstream `MTLCommandQueue`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def command_buffer(self) -> Optional[Retained[MTLCommandBuffer]]:
        return maybe_borrowed[MTLCommandBuffer](send[Int](self.ptr, "commandBuffer"))

    def command_buffer_with_unretained_references(self) -> Optional[Retained[MTLCommandBuffer]]:
        return maybe_borrowed[MTLCommandBuffer](send[Int](self.ptr, "commandBufferWithUnretainedReferences"))


@fieldwise_init
struct MTLCommandBuffer(ObjcObject):
    """Upstream `MTLCommandBuffer`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def render_command_encoder(self, descriptor: MTLRenderPassDescriptor) -> Optional[Retained[MTLRenderCommandEncoder]]:
        return maybe_borrowed[MTLRenderCommandEncoder](send[Int](self.ptr, "renderCommandEncoderWithDescriptor:", descriptor.as_ptr()))

    def compute_command_encoder(self) -> Optional[Retained[MTLComputeCommandEncoder]]:
        return maybe_borrowed[MTLComputeCommandEncoder](send[Int](self.ptr, "computeCommandEncoder"))

    def compute_command_encoder_with_descriptor(self, descriptor: MTLComputePassDescriptor) -> Optional[Retained[MTLComputeCommandEncoder]]:
        return maybe_borrowed[MTLComputeCommandEncoder](send[Int](self.ptr, "computeCommandEncoderWithDescriptor:", descriptor.as_ptr()))

    def blit_command_encoder(self) -> Optional[Retained[MTLBlitCommandEncoder]]:
        return maybe_borrowed[MTLBlitCommandEncoder](send[Int](self.ptr, "blitCommandEncoder"))

    def blit_command_encoder_with_descriptor(self, descriptor: MTLBlitPassDescriptor) -> Optional[Retained[MTLBlitCommandEncoder]]:
        return maybe_borrowed[MTLBlitCommandEncoder](send[Int](self.ptr, "blitCommandEncoderWithDescriptor:", descriptor.as_ptr()))

    def encode_wait_for_event(self, event: MTLEvent, value: UInt64):
        send_v(self.ptr, "encodeWaitForEvent:value:", event.as_ptr(), value)

    def encode_signal_event(self, event: MTLEvent, value: UInt64):
        send_v(self.ptr, "encodeSignalEvent:value:", event.as_ptr(), value)

    def present_drawable(self, drawable: MTLDrawable):
        send_v(self.ptr, "presentDrawable:", drawable.as_ptr())

    def commit(self):
        send_v(self.ptr, "commit")

    def wait_until_scheduled(self):
        send_v(self.ptr, "waitUntilScheduled")

    def wait_until_completed(self):
        send_v(self.ptr, "waitUntilCompleted")

    def status(self) -> MTLCommandBufferStatus:
        return send[MTLCommandBufferStatus](self.ptr, "status")

    def error(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "error"))

    def add_scheduled_handler(self, block: Int):
        send_v(self.ptr, "addScheduledHandler:", block)

    def add_completed_handler(self, block: Int):
        send_v(self.ptr, "addCompletedHandler:", block)


@fieldwise_init
struct MTLCommandEncoder(ObjcObject):
    """Upstream `MTLCommandEncoder`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def end_encoding(self):
        send_v(self.ptr, "endEncoding")


@fieldwise_init
struct MTLDrawable(ObjcObject):
    """Upstream `MTLDrawable`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def present(self):
        send_v(self.ptr, "present")

    def present_at_time(self, presentation_time: Float64):
        send_v(self.ptr, "presentAtTime:", presentation_time)

    def present_after_minimum_duration(self, duration: Float64):
        send_v(self.ptr, "presentAfterMinimumDuration:", duration)

    def add_presented_handler(self, block: Int):
        send_v(self.ptr, "addPresentedHandler:", block)

    def presented_time(self) -> Float64:
        return send[Float64](self.ptr, "presentedTime")

    def drawable_id(self) -> UInt:
        return send[UInt](self.ptr, "drawableID")


@fieldwise_init
struct MTLEvent(ObjcObject):
    """Upstream `MTLEvent`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def device(self) -> Optional[Retained[MTLDevice]]:
        return maybe_borrowed[MTLDevice](send[Int](self.ptr, "device"))


@fieldwise_init
struct MTLSharedEvent(ObjcObject):
    """Upstream `MTLSharedEvent` (derefs to `MTLEvent`: use `x.view[MTLEvent]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def signaled_value(self) -> UInt64:
        return send[UInt64](self.ptr, "signaledValue")

    def set_signaled_value(self, value: UInt64):
        send_v(self.ptr, "setSignaledValue:", value)

    def wait_until_signaled_value(self, value: UInt64, timeout_ms: UInt64) -> Bool:
        return send[Bool](self.ptr, "waitUntilSignaledValue:timeoutMS:", value, timeout_ms)

    def device(self) -> Optional[Retained[MTLDevice]]:
        """Forwarded to `MTLEvent` (upstream `Deref`)."""
        return self.view[MTLEvent]().device()

