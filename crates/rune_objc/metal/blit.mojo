# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/blit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/blit.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.metal.command import (MTLCommandEncoder)
from rune_objc.metal.enums import (MTLBlitOption)
from rune_objc.metal.resources import (MTLBuffer, MTLCounterSampleBuffer, MTLResource, MTLTexture)
from rune_objc.metal.types import (MTLOrigin, MTLSize)
from rune_objc.runtime.dispatch import (send_v)
from rune_objc.runtime.mod import (NSRange, ObjcObject)


@fieldwise_init
struct MTLBlitCommandEncoder(ObjcObject):
    """Upstream `MTLBlitCommandEncoder` (derefs to `MTLCommandEncoder`: use `x.view[MTLCommandEncoder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def synchronize_resource(self, resource: MTLResource):
        send_v(self.ptr, "synchronizeResource:", resource.as_ptr())

    def copy_from_buffer_to_buffer(self, source_buffer: MTLBuffer, source_offset: UInt, destination_buffer: MTLBuffer, destination_offset: UInt, size: UInt):
        send_v(self.ptr, "copyFromBuffer:sourceOffset:toBuffer:destinationOffset:size:", source_buffer.as_ptr(), source_offset, destination_buffer.as_ptr(), destination_offset, size)

    def copy_from_buffer_to_texture(self, source_buffer: MTLBuffer, source_offset: UInt, source_bytes_per_row: UInt, source_bytes_per_image: UInt, source_size: MTLSize, destination_texture: MTLTexture, destination_slice: UInt, destination_level: UInt, destination_origin: MTLOrigin):
        send_v(self.ptr, "copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:", source_buffer.as_ptr(), source_offset, source_bytes_per_row, source_bytes_per_image, source_size, destination_texture.as_ptr(), destination_slice, destination_level, destination_origin)

    def copy_from_buffer_to_texture_with_options(self, source_buffer: MTLBuffer, source_offset: UInt, source_bytes_per_row: UInt, source_bytes_per_image: UInt, source_size: MTLSize, destination_texture: MTLTexture, destination_slice: UInt, destination_level: UInt, destination_origin: MTLOrigin, options: MTLBlitOption):
        send_v(self.ptr, "copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:options:", source_buffer.as_ptr(), source_offset, source_bytes_per_row, source_bytes_per_image, source_size, destination_texture.as_ptr(), destination_slice, destination_level, destination_origin, options)

    def copy_from_texture_to_buffer(self, source_texture: MTLTexture, source_slice: UInt, source_level: UInt, source_origin: MTLOrigin, source_size: MTLSize, destination_buffer: MTLBuffer, destination_offset: UInt, destination_bytes_per_row: UInt, destination_bytes_per_image: UInt, options: MTLBlitOption):
        send_v(self.ptr, "copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toBuffer:destinationOffset:destinationBytesPerRow:destinationBytesPerImage:options:", source_texture.as_ptr(), source_slice, source_level, source_origin, source_size, destination_buffer.as_ptr(), destination_offset, destination_bytes_per_row, destination_bytes_per_image, options)

    def copy_from_texture_to_texture(self, source_texture: MTLTexture, source_slice: UInt, source_level: UInt, source_origin: MTLOrigin, source_size: MTLSize, destination_texture: MTLTexture, destination_slice: UInt, destination_level: UInt, destination_origin: MTLOrigin):
        send_v(self.ptr, "copyFromTexture:sourceSlice:sourceLevel:sourceOrigin:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:", source_texture.as_ptr(), source_slice, source_level, source_origin, source_size, destination_texture.as_ptr(), destination_slice, destination_level, destination_origin)

    def generate_mipmaps_for_texture(self, texture: MTLTexture):
        send_v(self.ptr, "generateMipmapsForTexture:", texture.as_ptr())

    def fill_buffer(self, buffer: MTLBuffer, range: NSRange, value: UInt8):
        send_v(self.ptr, "fillBuffer:range:value:", buffer.as_ptr(), range, value)

    def sample_counters_in_buffer(self, sample_buffer: MTLCounterSampleBuffer, sample_index: UInt, barrier: Bool):
        send_v(self.ptr, "sampleCountersInBuffer:atSampleIndex:withBarrier:", sample_buffer.as_ptr(), sample_index, barrier)

    def resolve_counters(self, sample_buffer: MTLCounterSampleBuffer, range: NSRange, destination_buffer: MTLBuffer, destination_offset: UInt):
        send_v(self.ptr, "resolveCounters:inRange:destinationBuffer:destinationOffset:", sample_buffer.as_ptr(), range, destination_buffer.as_ptr(), destination_offset)

    def end_encoding(self):
        """Forwarded to `MTLCommandEncoder` (upstream `Deref`)."""
        self.view[MTLCommandEncoder]().end_encoding()

