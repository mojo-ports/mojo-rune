# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_media/buffer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_media/buffer.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef, CfStatusResult)
from rune_objc.cf.string import (CFString)
from rune_objc.cf.sys import (CFGetTypeID, CFType, kCFAllocatorDefault)
from rune_objc.cf.values import (CFArray, CFDictionary)
from rune_objc.core_media.sys import (CMBlockBufferCopyDataBytes, CMBlockBufferGetDataLength, CMBlockBufferGetTypeID, CMFormatDescriptionCreate, CMFormatDescriptionGetExtension, CMFormatDescriptionGetExtensions, CMFormatDescriptionGetMediaSubType, CMFormatDescriptionGetMediaType, CMFormatDescriptionGetTypeID, CMSampleBufferCreateReadyWithImageBuffer, CMSampleBufferDataIsReady, CMSampleBufferGetDataBuffer, CMSampleBufferGetDecodeTimeStamp, CMSampleBufferGetDuration, CMSampleBufferGetFormatDescription, CMSampleBufferGetImageBuffer, CMSampleBufferGetNumSamples, CMSampleBufferGetPresentationTimeStamp, CMSampleBufferGetSampleAttachmentsArray, CMSampleBufferGetTypeID, CMSampleBufferIsValid, CMVideoFormatDescriptionCreateForImageBuffer, CMVideoFormatDescriptionGetDimensions)
from rune_objc.core_media.types import (CMSampleTimingInfo, CMTime, CMVideoDimensions, OSStatus, kCMBlockBufferBadOffsetParameterErr, kCMBlockBufferNoErr, kCMMediaType_Video)
from rune_objc.core_video.buffer import (CVImageBuffer, CVPixelBuffer)
from rune_objc.runtime.mod import (RefType, addr_of, box_value, free)


@fieldwise_init
struct CMFormatDescription(RefType):
    """Upstream `CMFormatDescription`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CMFormatDescriptionGetTypeID()

    @staticmethod
    def retain_if_type(raw: Int) -> Optional[CfRef[CMFormatDescription]]:
        if raw == 0 or CFGetTypeID(raw) != CMFormatDescription.cf_type_id():
            return None
        return CfRef[CMFormatDescription].from_get_rule(raw)

    @staticmethod
    def create(media_type: UInt32, media_sub_type: UInt32, extensions: Int) -> CfStatusResult[CMFormatDescription]:
        var raw = 0
        var status = CMFormatDescriptionCreate(kCFAllocatorDefault(), media_type, media_sub_type, extensions, addr_of(raw))
        return CfStatusResult[CMFormatDescription].of(status, raw)

    @staticmethod
    def create_for_image_buffer(image_buffer: CVImageBuffer) -> CfStatusResult[CMFormatDescription]:
        var raw = 0
        var status = CMVideoFormatDescriptionCreateForImageBuffer(kCFAllocatorDefault(), image_buffer.as_ptr(), addr_of(raw))
        return CfStatusResult[CMFormatDescription].of(status, raw)

    def media_type(self) -> UInt32:
        return CMFormatDescriptionGetMediaType(self.ptr)

    def media_sub_type(self) -> UInt32:
        return CMFormatDescriptionGetMediaSubType(self.ptr)

    def extensions(self) -> Optional[CfRef[CFDictionary]]:
        return CfRef[CFDictionary].from_get_rule(CMFormatDescriptionGetExtensions(self.ptr))

    def extension(self, key: CFString) -> Optional[CfRef[CFType]]:
        return CfRef[CFType].from_get_rule(CMFormatDescriptionGetExtension(self.ptr, key.as_ptr()))

    def video_dimensions(self) -> Optional[CMVideoDimensions]:
        if self.media_type() != kCMMediaType_Video:
            return None
        return CMVideoFormatDescriptionGetDimensions(self.ptr)


@fieldwise_init
struct CMSampleBuffer(RefType):
    """Upstream `CMSampleBuffer`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CMSampleBufferGetTypeID()

    @staticmethod
    def retain_if_type(raw: Int) -> Optional[CfRef[CMSampleBuffer]]:
        if raw == 0 or CFGetTypeID(raw) != CMSampleBuffer.cf_type_id():
            return None
        return CfRef[CMSampleBuffer].from_get_rule(raw)

    @staticmethod
    def create_ready_with_image_buffer(image_buffer: CVImageBuffer, format_description: CMFormatDescription, sample_timing: CMSampleTimingInfo) -> CfStatusResult[CMSampleBuffer]:
        var timing = box_value(sample_timing)
        var raw = 0
        var status = CMSampleBufferCreateReadyWithImageBuffer(kCFAllocatorDefault(), image_buffer.ptr, format_description.ptr, timing, addr_of(raw))
        free(timing)
        return CfStatusResult[CMSampleBuffer].of(status, raw)

    def is_valid(self) -> Bool:
        return CMSampleBufferIsValid(self.ptr) != 0

    def data_is_ready(self) -> Bool:
        return CMSampleBufferDataIsReady(self.ptr) != 0

    def num_samples(self) -> Int:
        return CMSampleBufferGetNumSamples(self.ptr)

    def presentation_time_stamp(self) -> CMTime:
        return CMSampleBufferGetPresentationTimeStamp(self.ptr)

    def duration(self) -> CMTime:
        return CMSampleBufferGetDuration(self.ptr)

    def decode_time_stamp(self) -> CMTime:
        return CMSampleBufferGetDecodeTimeStamp(self.ptr)

    def format_description(self) -> Optional[CfRef[CMFormatDescription]]:
        return CfRef[CMFormatDescription].from_get_rule(CMSampleBufferGetFormatDescription(self.ptr))

    def data_buffer(self) -> Optional[CfRef[CMBlockBuffer]]:
        return CfRef[CMBlockBuffer].from_get_rule(CMSampleBufferGetDataBuffer(self.ptr))

    def image_buffer(self) -> Optional[CfRef[CVImageBuffer]]:
        return CfRef[CVImageBuffer].from_get_rule(CMSampleBufferGetImageBuffer(self.ptr))

    def pixel_buffer(self) -> Optional[CfRef[CVPixelBuffer]]:
        var image = self.image_buffer()
        if not image:
            return None
        var img = image.take()
        if img.type_id() != CVPixelBuffer.cf_type_id():
            return None
        return img^.cast[CVPixelBuffer]()

    def sample_attachments_array(self, create_if_necessary: Bool) -> Optional[CfRef[CFArray]]:
        return CfRef[CFArray].from_get_rule(CMSampleBufferGetSampleAttachmentsArray(self.ptr, (UInt8(1) if create_if_necessary else UInt8(0))))


@fieldwise_init
struct CMBlockBuffer(RefType):
    """Upstream `CMBlockBuffer`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CMBlockBufferGetTypeID()

    @staticmethod
    def retain_if_type(raw: Int) -> Optional[CfRef[CMBlockBuffer]]:
        if raw == 0 or CFGetTypeID(raw) != CMBlockBuffer.cf_type_id():
            return None
        return CfRef[CMBlockBuffer].from_get_rule(raw)

    def data_length(self) -> UInt:
        return CMBlockBufferGetDataLength(self.ptr)

    def is_empty(self) -> Bool:
        return self.data_length() == 0

    def copy_data_bytes(self, offset: UInt, mut dst: List[UInt8]) -> OSStatus:
        """Deviation: returns the status (`kCMBlockBufferNoErr` on success) instead of a `Result`."""
        if len(dst) == 0:
            return kCMBlockBufferNoErr if offset <= self.data_length() else kCMBlockBufferBadOffsetParameterErr
        return CMBlockBufferCopyDataBytes(self.ptr, offset, UInt(len(dst)), Int(dst.unsafe_ptr()))

