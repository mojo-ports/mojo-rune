# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_media/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_media/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.core_media.types import (CMSampleTimingInfo, CMTime, CMTimeRange, CMTimeRoundingMethod, CMVideoDimensions)
from rune_objc.runtime.mod import (cfn, global_ptr, global_value)


comptime CMFormatDescriptionRef = Int  # *const CMFormatDescription
comptime CMSampleBufferRef = Int  # *const CMSampleBuffer
comptime CMBlockBufferRef = Int  # *const CMBlockBuffer


def kCMTimeInvalid() -> CMTime:
    return global_value[CMTime]("kCMTimeInvalid")


def kCMTimeIndefinite() -> CMTime:
    return global_value[CMTime]("kCMTimeIndefinite")


def kCMTimePositiveInfinity() -> CMTime:
    return global_value[CMTime]("kCMTimePositiveInfinity")


def kCMTimeNegativeInfinity() -> CMTime:
    return global_value[CMTime]("kCMTimeNegativeInfinity")


def kCMTimeZero() -> CMTime:
    return global_value[CMTime]("kCMTimeZero")


def kCMTimeRangeZero() -> CMTimeRange:
    return global_value[CMTimeRange]("kCMTimeRangeZero")


def kCMTimeRangeInvalid() -> CMTimeRange:
    return global_value[CMTimeRange]("kCMTimeRangeInvalid")


def kCMTimingInfoInvalid() -> CMSampleTimingInfo:
    return global_value[CMSampleTimingInfo]("kCMTimingInfoInvalid")


def kCMFormatDescriptionExtension_ColorPrimaries() -> Int:
    return global_ptr("kCMFormatDescriptionExtension_ColorPrimaries")


def kCMFormatDescriptionColorPrimaries_ITU_R_709_2() -> Int:
    return global_ptr("kCMFormatDescriptionColorPrimaries_ITU_R_709_2")


def kCMFormatDescriptionColorPrimaries_EBU_3213() -> Int:
    return global_ptr("kCMFormatDescriptionColorPrimaries_EBU_3213")


def kCMFormatDescriptionColorPrimaries_SMPTE_C() -> Int:
    return global_ptr("kCMFormatDescriptionColorPrimaries_SMPTE_C")


def kCMFormatDescriptionColorPrimaries_DCI_P3() -> Int:
    return global_ptr("kCMFormatDescriptionColorPrimaries_DCI_P3")


def kCMFormatDescriptionColorPrimaries_P3_D65() -> Int:
    return global_ptr("kCMFormatDescriptionColorPrimaries_P3_D65")


def kCMFormatDescriptionColorPrimaries_ITU_R_2020() -> Int:
    return global_ptr("kCMFormatDescriptionColorPrimaries_ITU_R_2020")


def kCMFormatDescriptionExtension_TransferFunction() -> Int:
    return global_ptr("kCMFormatDescriptionExtension_TransferFunction")


def kCMFormatDescriptionTransferFunction_ITU_R_709_2() -> Int:
    return global_ptr("kCMFormatDescriptionTransferFunction_ITU_R_709_2")


def kCMFormatDescriptionTransferFunction_ITU_R_2020() -> Int:
    return global_ptr("kCMFormatDescriptionTransferFunction_ITU_R_2020")


def kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ() -> Int:
    return global_ptr("kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ")


def kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG() -> Int:
    return global_ptr("kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG")


def kCMFormatDescriptionTransferFunction_Linear() -> Int:
    return global_ptr("kCMFormatDescriptionTransferFunction_Linear")


def kCMFormatDescriptionTransferFunction_sRGB() -> Int:
    return global_ptr("kCMFormatDescriptionTransferFunction_sRGB")


def kCMFormatDescriptionExtension_YCbCrMatrix() -> Int:
    return global_ptr("kCMFormatDescriptionExtension_YCbCrMatrix")


def kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2() -> Int:
    return global_ptr("kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2")


def kCMFormatDescriptionYCbCrMatrix_ITU_R_601_4() -> Int:
    return global_ptr("kCMFormatDescriptionYCbCrMatrix_ITU_R_601_4")


def kCMFormatDescriptionYCbCrMatrix_ITU_R_2020() -> Int:
    return global_ptr("kCMFormatDescriptionYCbCrMatrix_ITU_R_2020")


def kCMFormatDescriptionExtension_FullRangeVideo() -> Int:
    return global_ptr("kCMFormatDescriptionExtension_FullRangeVideo")


def kCMFormatDescriptionExtension_ICCProfile() -> Int:
    return global_ptr("kCMFormatDescriptionExtension_ICCProfile")


def CMTimeMake(value: Int64, timescale: Int32) -> CMTime:
    return cfn[def(Int64, Int32) thin abi("C") -> CMTime]("CMTimeMake")(value, timescale)


def CMTimeMakeWithEpoch(value: Int64, timescale: Int32, epoch: Int64) -> CMTime:
    return cfn[def(Int64, Int32, Int64) thin abi("C") -> CMTime]("CMTimeMakeWithEpoch")(value, timescale, epoch)


def CMTimeMakeWithSeconds(seconds: Float64, preferred_timescale: Int32) -> CMTime:
    return cfn[def(Float64, Int32) thin abi("C") -> CMTime]("CMTimeMakeWithSeconds")(seconds, preferred_timescale)


def CMTimeGetSeconds(time: CMTime) -> Float64:
    return cfn[def(CMTime) thin abi("C") -> Float64]("CMTimeGetSeconds")(time)


def CMTimeCompare(time1: CMTime, time2: CMTime) -> Int32:
    return cfn[def(CMTime, CMTime) thin abi("C") -> Int32]("CMTimeCompare")(time1, time2)


def CMTimeConvertScale(time: CMTime, new_timescale: Int32, method: CMTimeRoundingMethod) -> CMTime:
    return cfn[def(CMTime, Int32, CMTimeRoundingMethod) thin abi("C") -> CMTime]("CMTimeConvertScale")(time, new_timescale, method)


def CMTimeRangeMake(start: CMTime, duration: CMTime) -> CMTimeRange:
    return cfn[def(CMTime, CMTime) thin abi("C") -> CMTimeRange]("CMTimeRangeMake")(start, duration)


def CMTimeRangeFromTimeToTime(start: CMTime, end: CMTime) -> CMTimeRange:
    return cfn[def(CMTime, CMTime) thin abi("C") -> CMTimeRange]("CMTimeRangeFromTimeToTime")(start, end)


def CMTimeRangeGetEnd(range: CMTimeRange) -> CMTime:
    return cfn[def(CMTimeRange) thin abi("C") -> CMTime]("CMTimeRangeGetEnd")(range)


def CMTimeRangeEqual(range1: CMTimeRange, range2: CMTimeRange) -> UInt8:
    return cfn[def(CMTimeRange, CMTimeRange) thin abi("C") -> UInt8]("CMTimeRangeEqual")(range1, range2)


def CMTimeRangeContainsTime(range: CMTimeRange, time: CMTime) -> UInt8:
    return cfn[def(CMTimeRange, CMTime) thin abi("C") -> UInt8]("CMTimeRangeContainsTime")(range, time)


def CMFormatDescriptionGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CMFormatDescriptionGetTypeID")()


def CMFormatDescriptionCreate(allocator: Int, media_type: UInt32, media_sub_type: UInt32, extensions: Int, format_description_out: Int) -> Int32:
    return cfn[def(Int, UInt32, UInt32, Int, Int) thin abi("C") -> Int32]("CMFormatDescriptionCreate")(allocator, media_type, media_sub_type, extensions, format_description_out)


def CMFormatDescriptionGetMediaType(desc: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("CMFormatDescriptionGetMediaType")(desc)


def CMFormatDescriptionGetMediaSubType(desc: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("CMFormatDescriptionGetMediaSubType")(desc)


def CMFormatDescriptionGetExtensions(desc: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CMFormatDescriptionGetExtensions")(desc)


def CMFormatDescriptionGetExtension(desc: Int, extension_key: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CMFormatDescriptionGetExtension")(desc, extension_key)


def CMVideoFormatDescriptionCreateForImageBuffer(allocator: Int, image_buffer: Int, format_description_out: Int) -> Int32:
    return cfn[def(Int, Int, Int) thin abi("C") -> Int32]("CMVideoFormatDescriptionCreateForImageBuffer")(allocator, image_buffer, format_description_out)


def CMVideoFormatDescriptionGetDimensions(video_desc: Int) -> CMVideoDimensions:
    return cfn[def(Int) thin abi("C") -> CMVideoDimensions]("CMVideoFormatDescriptionGetDimensions")(video_desc)


def CMSampleBufferGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CMSampleBufferGetTypeID")()


def CMSampleBufferCreateReadyWithImageBuffer(allocator: Int, image_buffer: Int, format_description: Int, sample_timing: Int, sample_buffer_out: Int) -> Int32:
    return cfn[def(Int, Int, Int, Int, Int) thin abi("C") -> Int32]("CMSampleBufferCreateReadyWithImageBuffer")(allocator, image_buffer, format_description, sample_timing, sample_buffer_out)


def CMSampleBufferIsValid(sbuf: Int) -> UInt8:
    return cfn[def(Int) thin abi("C") -> UInt8]("CMSampleBufferIsValid")(sbuf)


def CMSampleBufferDataIsReady(sbuf: Int) -> UInt8:
    return cfn[def(Int) thin abi("C") -> UInt8]("CMSampleBufferDataIsReady")(sbuf)


def CMSampleBufferGetNumSamples(sbuf: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CMSampleBufferGetNumSamples")(sbuf)


def CMSampleBufferGetDuration(sbuf: Int) -> CMTime:
    return cfn[def(Int) thin abi("C") -> CMTime]("CMSampleBufferGetDuration")(sbuf)


def CMSampleBufferGetPresentationTimeStamp(sbuf: Int) -> CMTime:
    return cfn[def(Int) thin abi("C") -> CMTime]("CMSampleBufferGetPresentationTimeStamp")(sbuf)


def CMSampleBufferGetDecodeTimeStamp(sbuf: Int) -> CMTime:
    return cfn[def(Int) thin abi("C") -> CMTime]("CMSampleBufferGetDecodeTimeStamp")(sbuf)


def CMSampleBufferGetFormatDescription(sbuf: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CMSampleBufferGetFormatDescription")(sbuf)


def CMSampleBufferGetDataBuffer(sbuf: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CMSampleBufferGetDataBuffer")(sbuf)


def CMSampleBufferGetImageBuffer(sbuf: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CMSampleBufferGetImageBuffer")(sbuf)


def CMSampleBufferGetSampleAttachmentsArray(sbuf: Int, create_if_necessary: UInt8) -> Int:
    return cfn[def(Int, UInt8) thin abi("C") -> Int]("CMSampleBufferGetSampleAttachmentsArray")(sbuf, create_if_necessary)


def CMBlockBufferGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CMBlockBufferGetTypeID")()


def CMBlockBufferGetDataLength(the_buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CMBlockBufferGetDataLength")(the_buffer)


def CMBlockBufferCopyDataBytes(the_source_buffer: Int, offset_to_data: UInt, data_length: UInt, destination: Int) -> Int32:
    return cfn[def(Int, UInt, UInt, Int) thin abi("C") -> Int32]("CMBlockBufferCopyDataBytes")(the_source_buffer, offset_to_data, data_length, destination)


def CMBlockBufferGetDataPointer(the_buffer: Int, offset: UInt, length_at_offset_out: Int, total_length_out: Int, data_pointer_out: Int) -> Int32:
    return cfn[def(Int, UInt, Int, Int, Int) thin abi("C") -> Int32]("CMBlockBufferGetDataPointer")(the_buffer, offset, length_at_offset_out, total_length_out, data_pointer_out)


