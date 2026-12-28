# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/device.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/device.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.cf.values import (CFArray)
from rune_objc.foundation.sys import (FoundationResult, finish_retained_err)
from rune_objc.io_surface import (IOSurface)
from rune_objc.macros import (maybe_borrowed, maybe_owned, ns_str, responds_to)
from rune_objc.metal.command import (MTLCommandQueue, MTLEvent, MTLSharedEvent)
from rune_objc.metal.enums import (MTLArgumentBuffersTier, MTLCounterSamplingPoint, MTLGPUFamily, MTLPipelineOption, MTLResourceOptions)
from rune_objc.metal.pipeline import (MTLComputePipelineDescriptor, MTLRenderPipelineDescriptor)
from rune_objc.metal.resources import (MTLBinaryArchive, MTLBinaryArchiveDescriptor, MTLBuffer, MTLCounterSampleBuffer, MTLCounterSampleBufferDescriptor, MTLLibrary, MTLTexture, MTLTextureDescriptor)
from rune_objc.metal.state import (MTLDepthStencilDescriptor, MTLSamplerDescriptor)
from rune_objc.metal.sys import (MTLComputePipelineState, MTLDepthStencilState, MTLRenderPipelineState, MTLSamplerState)
from rune_objc.metal.types import (MTLSize)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send)
from rune_objc.runtime.mod import (ObjcObject, addr_of)


@fieldwise_init
struct MTLArchitecture(ObjcObject):
    """Upstream `MTLArchitecture`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "MTLArchitecture.name returned NULL")


@fieldwise_init
struct MTLDevice(ObjcObject):
    """Upstream `MTLDevice`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "MTLDevice.name returned NULL")

    def registry_id(self) -> UInt64:
        return send[UInt64](self.ptr, "registryID")

    def architecture(self) -> Optional[Retained[MTLArchitecture]]:
        if not responds_to(self.ptr, "architecture"):
            return None
        return maybe_borrowed[MTLArchitecture](send[Int](self.ptr, "architecture"))

    def max_threads_per_threadgroup(self) -> MTLSize:
        return send[MTLSize](self.ptr, "maxThreadsPerThreadgroup")

    def is_low_power(self) -> Bool:
        if not responds_to(self.ptr, "isLowPower"):
            return False
        return send[Bool](self.ptr, "isLowPower")

    def is_headless(self) -> Bool:
        if not responds_to(self.ptr, "isHeadless"):
            return False
        return send[Bool](self.ptr, "isHeadless")

    def is_removable(self) -> Bool:
        if not responds_to(self.ptr, "isRemovable"):
            return False
        return send[Bool](self.ptr, "isRemovable")

    def has_unified_memory(self) -> Bool:
        return send[Bool](self.ptr, "hasUnifiedMemory")

    def recommended_max_working_set_size(self) -> UInt64:
        return send[UInt64](self.ptr, "recommendedMaxWorkingSetSize")

    def current_allocated_size(self) -> UInt:
        return send[UInt](self.ptr, "currentAllocatedSize")

    def max_buffer_length(self) -> UInt:
        return send[UInt](self.ptr, "maxBufferLength")

    def max_threadgroup_memory_length(self) -> UInt:
        return send[UInt](self.ptr, "maxThreadgroupMemoryLength")

    def argument_buffers_support(self) -> MTLArgumentBuffersTier:
        return send[MTLArgumentBuffersTier](self.ptr, "argumentBuffersSupport")

    def supports_32bit_float_filtering(self) -> Bool:
        return send[Bool](self.ptr, "supports32BitFloatFiltering")

    def supports_bc_texture_compression(self) -> Bool:
        if not responds_to(self.ptr, "supportsBCTextureCompression"):
            return False
        return send[Bool](self.ptr, "supportsBCTextureCompression")

    def supports_family(self, family: MTLGPUFamily) -> Bool:
        return send[Bool](self.ptr, "supportsFamily:", family)

    def supports_texture_sample_count(self, sample_count: UInt) -> Bool:
        return send[Bool](self.ptr, "supportsTextureSampleCount:", sample_count)

    def supports_counter_sampling(self, point: MTLCounterSamplingPoint) -> Bool:
        return send[Bool](self.ptr, "supportsCounterSampling:", point)

    def supports_raytracing(self) -> Bool:
        return send[Bool](self.ptr, "supportsRaytracing")

    def supports_raytracing_from_render(self) -> Bool:
        return send[Bool](self.ptr, "supportsRaytracingFromRender")

    def counter_sets(self) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_get_rule(send[Int](self.ptr, "counterSets"))

    def new_command_queue(self) -> Optional[Retained[MTLCommandQueue]]:
        return maybe_owned[MTLCommandQueue](send[Int](self.ptr, "newCommandQueue"))

    def new_buffer_with_length(self, length: UInt, options: MTLResourceOptions) -> Optional[Retained[MTLBuffer]]:
        return maybe_owned[MTLBuffer](send[Int](self.ptr, "newBufferWithLength:options:", length, options))

    def new_buffer_with_bytes(self, bytes: Int, length: UInt, options: MTLResourceOptions) -> Optional[Retained[MTLBuffer]]:
        return maybe_owned[MTLBuffer](send[Int](self.ptr, "newBufferWithBytes:length:options:", bytes, length, options))

    def new_texture_with_descriptor(self, descriptor: MTLTextureDescriptor) -> Optional[Retained[MTLTexture]]:
        return maybe_owned[MTLTexture](send[Int](self.ptr, "newTextureWithDescriptor:", descriptor.as_ptr()))

    def new_texture_with_iosurface_raw(self, descriptor: MTLTextureDescriptor, iosurface: Int, plane: UInt) -> Optional[Retained[MTLTexture]]:
        return maybe_owned[MTLTexture](send[Int](self.ptr, "newTextureWithDescriptor:iosurface:plane:", descriptor.as_ptr(), iosurface, plane))

    def new_texture_with_iosurface(self, descriptor: MTLTextureDescriptor, iosurface: IOSurface, plane: UInt) -> Optional[Retained[MTLTexture]]:
        return self.new_texture_with_iosurface_raw(descriptor, iosurface.ptr, plane)

    def new_sampler_state(self, descriptor: MTLSamplerDescriptor) -> Optional[Retained[MTLSamplerState]]:
        return maybe_owned[MTLSamplerState](send[Int](self.ptr, "newSamplerStateWithDescriptor:", descriptor.as_ptr()))

    def new_depth_stencil_state(self, descriptor: MTLDepthStencilDescriptor) -> Optional[Retained[MTLDepthStencilState]]:
        return maybe_owned[MTLDepthStencilState](send[Int](self.ptr, "newDepthStencilStateWithDescriptor:", descriptor.as_ptr()))

    def new_library_with_source(self, source: NSString, options: Int) -> FoundationResult[MTLLibrary]:
        var err = 0
        return finish_retained_err[MTLLibrary](send[Int](self.ptr, "newLibraryWithSource:options:error:", source.as_objc_ptr(), options, addr_of(err)), err)

    def new_library_with_data(self, data: Int) -> FoundationResult[MTLLibrary]:
        var err = 0
        return finish_retained_err[MTLLibrary](send[Int](self.ptr, "newLibraryWithData:error:", data, addr_of(err)), err)

    def new_render_pipeline_state(self, descriptor: MTLRenderPipelineDescriptor, options: MTLPipelineOption, reflection: Int = 0) -> FoundationResult[MTLRenderPipelineState]:
        """`reflection` is an `id*` out-slot (written autoreleased) or 0 (upstream `Option<&mut ..>`)."""
        var err = 0
        var raw = send[Int](self.ptr, "newRenderPipelineStateWithDescriptor:options:reflection:error:", descriptor.ptr, options, reflection, addr_of(err))
        return finish_retained_err[MTLRenderPipelineState](raw, err)

    def new_compute_pipeline_state(self, descriptor: MTLComputePipelineDescriptor, options: MTLPipelineOption, reflection: Int = 0) -> FoundationResult[MTLComputePipelineState]:
        """`reflection` is an `id*` out-slot (written autoreleased) or 0 (upstream `Option<&mut ..>`)."""
        var err = 0
        var raw = send[Int](self.ptr, "newComputePipelineStateWithDescriptor:options:reflection:error:", descriptor.ptr, options, reflection, addr_of(err))
        return finish_retained_err[MTLComputePipelineState](raw, err)

    def new_binary_archive(self, descriptor: MTLBinaryArchiveDescriptor) -> FoundationResult[MTLBinaryArchive]:
        var err = 0
        return finish_retained_err[MTLBinaryArchive](send[Int](self.ptr, "newBinaryArchiveWithDescriptor:error:", descriptor.as_ptr(), addr_of(err)), err)

    def new_counter_sample_buffer(self, descriptor: MTLCounterSampleBufferDescriptor) -> FoundationResult[MTLCounterSampleBuffer]:
        var err = 0
        return finish_retained_err[MTLCounterSampleBuffer](send[Int](self.ptr, "newCounterSampleBufferWithDescriptor:error:", descriptor.as_ptr(), addr_of(err)), err)

    def new_event(self) -> Optional[Retained[MTLEvent]]:
        return maybe_owned[MTLEvent](send[Int](self.ptr, "newEvent"))

    def new_shared_event(self) -> Optional[Retained[MTLSharedEvent]]:
        return maybe_owned[MTLSharedEvent](send[Int](self.ptr, "newSharedEvent"))

