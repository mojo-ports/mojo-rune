# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/metal/resources.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `metal/resources.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.cf.values import (CFArray)
from rune_objc.foundation.sys import (UnitResult, finish_bool_err)
from rune_objc.macros import (maybe_owned, ns_str, objc_new)
from rune_objc.metal.enums import (MTLLanguageVersion, MTLPurgeableState, MTLResourceOptions, MTLStorageMode, MTLTextureType, MTLTextureUsage)
from rune_objc.metal.formats import (MTLPixelFormat)
from rune_objc.metal.pipeline import (MTLComputePipelineDescriptor, MTLRenderPipelineDescriptor)
from rune_objc.metal.types import (MTLRegion)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (NSRange, ObjcObject, addr_of, expect)


@fieldwise_init
struct MTLResource(ObjcObject):
    """Upstream `MTLResource`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def storage_mode(self) -> MTLStorageMode:
        return send[MTLStorageMode](self.ptr, "storageMode")

    def set_purgeable_state(self, state: MTLPurgeableState) -> MTLPurgeableState:
        return send[MTLPurgeableState](self.ptr, "setPurgeableState:", state)

    def allocated_size(self) -> UInt:
        return send[UInt](self.ptr, "allocatedSize")


@fieldwise_init
struct MTLBuffer(ObjcObject):
    """Upstream `MTLBuffer` (derefs to `MTLResource`: use `x.view[MTLResource]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def length(self) -> UInt:
        return send[UInt](self.ptr, "length")

    def contents(self) -> Int:
        return send[Int](self.ptr, "contents")

    def did_modify_range(self, range: NSRange):
        send_v(self.ptr, "didModifyRange:", range)

    def storage_mode(self) -> MTLStorageMode:
        """Forwarded to `MTLResource` (upstream `Deref`)."""
        return self.view[MTLResource]().storage_mode()

    def set_purgeable_state(self, state: MTLPurgeableState) -> MTLPurgeableState:
        """Forwarded to `MTLResource` (upstream `Deref`)."""
        return self.view[MTLResource]().set_purgeable_state(state)

    def allocated_size(self) -> UInt:
        """Forwarded to `MTLResource` (upstream `Deref`)."""
        return self.view[MTLResource]().allocated_size()


@fieldwise_init
struct MTLTexture(ObjcObject):
    """Upstream `MTLTexture` (derefs to `MTLResource`: use `x.view[MTLResource]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def texture_type(self) -> MTLTextureType:
        return send[MTLTextureType](self.ptr, "textureType")

    def pixel_format(self) -> MTLPixelFormat:
        return send[MTLPixelFormat](self.ptr, "pixelFormat")

    def width(self) -> UInt:
        return send[UInt](self.ptr, "width")

    def height(self) -> UInt:
        return send[UInt](self.ptr, "height")

    def depth(self) -> UInt:
        return send[UInt](self.ptr, "depth")

    def mipmap_level_count(self) -> UInt:
        return send[UInt](self.ptr, "mipmapLevelCount")

    def sample_count(self) -> UInt:
        return send[UInt](self.ptr, "sampleCount")

    def array_length(self) -> UInt:
        return send[UInt](self.ptr, "arrayLength")

    def usage(self) -> MTLTextureUsage:
        return send[MTLTextureUsage](self.ptr, "usage")

    def get_bytes(self, pixel_bytes: Int, bytes_per_row: UInt, bytes_per_image: UInt, region: MTLRegion, mipmap_level: UInt, slice: UInt):
        send_v(self.ptr, "getBytes:bytesPerRow:bytesPerImage:fromRegion:mipmapLevel:slice:", pixel_bytes, bytes_per_row, bytes_per_image, region, mipmap_level, slice)

    def replace_region(self, region: MTLRegion, mipmap_level: UInt, slice: UInt, pixel_bytes: Int, bytes_per_row: UInt, bytes_per_image: UInt):
        send_v(self.ptr, "replaceRegion:mipmapLevel:slice:withBytes:bytesPerRow:bytesPerImage:", region, mipmap_level, slice, pixel_bytes, bytes_per_row, bytes_per_image)

    def new_texture_view(self, pixel_format: MTLPixelFormat, texture_type: MTLTextureType, levels: NSRange, slices: NSRange) -> Optional[Retained[MTLTexture]]:
        return maybe_owned[MTLTexture](send[Int](self.ptr, "newTextureViewWithPixelFormat:textureType:levels:slices:", pixel_format, texture_type, levels, slices))

    def storage_mode(self) -> MTLStorageMode:
        """Forwarded to `MTLResource` (upstream `Deref`)."""
        return self.view[MTLResource]().storage_mode()

    def set_purgeable_state(self, state: MTLPurgeableState) -> MTLPurgeableState:
        """Forwarded to `MTLResource` (upstream `Deref`)."""
        return self.view[MTLResource]().set_purgeable_state(state)

    def allocated_size(self) -> UInt:
        """Forwarded to `MTLResource` (upstream `Deref`)."""
        return self.view[MTLResource]().allocated_size()


@fieldwise_init
struct MTLTextureDescriptor(ObjcObject):
    """Upstream `MTLTextureDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLTextureDescriptor]:
        return objc_new[MTLTextureDescriptor]("MTLTextureDescriptor")

    def set_texture_type(self, texture_type: MTLTextureType):
        send_v(self.ptr, "setTextureType:", texture_type)

    def set_pixel_format(self, pixel_format: MTLPixelFormat):
        send_v(self.ptr, "setPixelFormat:", pixel_format)

    def set_width(self, width: UInt):
        send_v(self.ptr, "setWidth:", width)

    def set_height(self, height: UInt):
        send_v(self.ptr, "setHeight:", height)

    def set_depth(self, depth: UInt):
        send_v(self.ptr, "setDepth:", depth)

    def set_mipmap_level_count(self, count: UInt):
        send_v(self.ptr, "setMipmapLevelCount:", count)

    def set_sample_count(self, count: UInt):
        send_v(self.ptr, "setSampleCount:", count)

    def set_array_length(self, length: UInt):
        send_v(self.ptr, "setArrayLength:", length)

    def set_resource_options(self, options: MTLResourceOptions):
        send_v(self.ptr, "setResourceOptions:", options)

    def set_storage_mode(self, mode: MTLStorageMode):
        send_v(self.ptr, "setStorageMode:", mode)

    def set_usage(self, usage: MTLTextureUsage):
        send_v(self.ptr, "setUsage:", usage)


@fieldwise_init
struct MTLCompileOptions(ObjcObject):
    """Upstream `MTLCompileOptions`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLCompileOptions]:
        return objc_new[MTLCompileOptions]("MTLCompileOptions")

    def set_fast_math_enabled(self, enabled: Bool):
        send_v(self.ptr, "setFastMathEnabled:", enabled)

    def set_language_version(self, version: MTLLanguageVersion):
        send_v(self.ptr, "setLanguageVersion:", version)

    def set_preserve_invariance(self, preserve: Bool):
        send_v(self.ptr, "setPreserveInvariance:", preserve)


@fieldwise_init
struct MTLLibrary(ObjcObject):
    """Upstream `MTLLibrary`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def new_function_with_name(self, name: NSString) -> Optional[Retained[MTLFunction]]:
        return maybe_owned[MTLFunction](send[Int](self.ptr, "newFunctionWithName:", name.as_objc_ptr()))

    def function_names(self) -> CfRef[CFArray]:
        return expect(CfRef[CFArray].from_get_rule(send[Int](self.ptr, "functionNames")), "MTLLibrary.functionNames returned NULL")


@fieldwise_init
struct MTLFunction(ObjcObject):
    """Upstream `MTLFunction`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "MTLFunction.name returned NULL")


@fieldwise_init
struct MTLBinaryArchiveDescriptor(ObjcObject):
    """Upstream `MTLBinaryArchiveDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLBinaryArchiveDescriptor]:
        return objc_new[MTLBinaryArchiveDescriptor]("MTLBinaryArchiveDescriptor")

    def set_url(self, url: Int):
        send_v(self.ptr, "setUrl:", url)


@fieldwise_init
struct MTLBinaryArchive(ObjcObject):
    """Upstream `MTLBinaryArchive`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def add_render_pipeline_functions(self, descriptor: MTLRenderPipelineDescriptor) -> UnitResult:
        var err = 0
        return finish_bool_err(send[Bool](self.ptr, "addRenderPipelineFunctionsWithDescriptor:error:", descriptor.as_ptr(), addr_of(err)), err)

    def add_compute_pipeline_functions(self, descriptor: MTLComputePipelineDescriptor) -> UnitResult:
        var err = 0
        return finish_bool_err(send[Bool](self.ptr, "addComputePipelineFunctionsWithDescriptor:error:", descriptor.as_ptr(), addr_of(err)), err)

    def serialize_to_url(self, url: Int) -> UnitResult:
        var err = 0
        return finish_bool_err(send[Bool](self.ptr, "serializeToURL:error:", url, addr_of(err)), err)


@fieldwise_init
struct MTLCounterSet(ObjcObject):
    """Upstream `MTLCounterSet`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "MTLCounterSet.name returned NULL")


@fieldwise_init
struct MTLCounterSampleBufferDescriptor(ObjcObject):
    """Upstream `MTLCounterSampleBufferDescriptor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[MTLCounterSampleBufferDescriptor]:
        return objc_new[MTLCounterSampleBufferDescriptor]("MTLCounterSampleBufferDescriptor")

    def set_counter_set(self, counter_set: Int):
        send_v(self.ptr, "setCounterSet:", counter_set)

    def set_storage_mode(self, mode: MTLStorageMode):
        send_v(self.ptr, "setStorageMode:", mode)

    def set_sample_count(self, count: UInt):
        send_v(self.ptr, "setSampleCount:", count)


@fieldwise_init
struct MTLCounterSampleBuffer(ObjcObject):
    """Upstream `MTLCounterSampleBuffer`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def label(self) -> NSString:
        return ns_str(send[Int](self.ptr, "label"), "MTLCounterSampleBuffer.label returned NULL")

    def sample_count(self) -> UInt:
        return send[UInt](self.ptr, "sampleCount")

