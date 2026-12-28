# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/compute.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/compute.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.metal.command import (MTLCommandEncoder)
from rune_objc.metal.resources import (MTLBuffer, MTLCounterSampleBuffer)
from rune_objc.metal.sys import (MTLComputePipelineState)
from rune_objc.metal.types import (MTLSize)
from rune_objc.runtime.dispatch import (send_v)
from rune_objc.runtime.mod import (ObjcObject)


@fieldwise_init
struct MTLComputeCommandEncoder(ObjcObject):
    """Upstream `MTLComputeCommandEncoder` (derefs to `MTLCommandEncoder`: use `x.view[MTLCommandEncoder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_compute_pipeline_state(self, state: MTLComputePipelineState):
        send_v(self.ptr, "setComputePipelineState:", state.as_ptr())

    def set_bytes(self, bytes: Int, length: UInt, index: UInt):
        send_v(self.ptr, "setBytes:length:atIndex:", bytes, length, index)

    def set_buffer(self, buffer: Int, offset: UInt, index: UInt):
        send_v(self.ptr, "setBuffer:offset:atIndex:", buffer, offset, index)

    def set_texture(self, texture: Int, index: UInt):
        send_v(self.ptr, "setTexture:atIndex:", texture, index)

    def set_sampler_state(self, sampler: Int, index: UInt):
        send_v(self.ptr, "setSamplerState:atIndex:", sampler, index)

    def set_threadgroup_memory_length(self, length: UInt, index: UInt):
        send_v(self.ptr, "setThreadgroupMemoryLength:atIndex:", length, index)

    def dispatch_threadgroups(self, threadgroups_per_grid: MTLSize, threads_per_threadgroup: MTLSize):
        send_v(self.ptr, "dispatchThreadgroups:threadsPerThreadgroup:", threadgroups_per_grid, threads_per_threadgroup)

    def dispatch_threadgroups_indirect(self, indirect_buffer: MTLBuffer, indirect_buffer_offset: UInt, threads_per_threadgroup: MTLSize):
        send_v(self.ptr, "dispatchThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerThreadgroup:", indirect_buffer.as_ptr(), indirect_buffer_offset, threads_per_threadgroup)

    def sample_counters_in_buffer(self, sample_buffer: MTLCounterSampleBuffer, sample_index: UInt, barrier: Bool):
        send_v(self.ptr, "sampleCountersInBuffer:atSampleIndex:withBarrier:", sample_buffer.as_ptr(), sample_index, barrier)

    def end_encoding(self):
        """Forwarded to `MTLCommandEncoder` (upstream `Deref`)."""
        self.view[MTLCommandEncoder]().end_encoding()

