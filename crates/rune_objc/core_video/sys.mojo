# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_video/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_video/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.core_video.types import (CVAttachmentMode, CVPixelBufferLockFlags, CVTime)
from rune_objc.metal.formats import (MTLPixelFormat)
from rune_objc.runtime.mod import (CGRect, CGSize, cfn, global_ptr, global_value)


comptime CVBufferRef = Int  # *const CVBuffer
comptime CVImageBufferRef = Int  # *const CVImageBuffer
comptime CVPixelBufferRef = Int  # *const CVPixelBuffer
comptime CVMetalTextureRef = Int  # *const CVMetalTexture
comptime CVMetalTextureCacheRef = Int  # *const CVMetalTextureCache
comptime CVDisplayLinkRef = Int  # *const CVDisplayLink
comptime CVDisplayLinkOutputCallback = Int  # Option< unsafe extern "C-unwind" fn( NonNull<CVDisplayLink>, NonNull<CVTimeStamp>, NonNull<CVTimeStamp>, CVOptionFlags, NonNull<CVOptionFlags>, *mut c_void, ) -> CVReturn, >
comptime CVPixelBufferReleaseBytesCallback = Int  # Option<unsafe extern "C-unwind" fn(*mut c_void, *const c_void)>
comptime CVPixelBufferReleasePlanarBytesCallback = Int  # Option< unsafe extern "C-unwind" fn(*mut c_void, *const c_void, usize, usize, *mut *const c_void), >


def kCVZeroTime() -> CVTime:
    return global_value[CVTime]("kCVZeroTime")


def kCVIndefiniteTime() -> CVTime:
    return global_value[CVTime]("kCVIndefiniteTime")


def kCVBufferPropagatedAttachmentsKey() -> Int:
    return global_ptr("kCVBufferPropagatedAttachmentsKey")


def kCVBufferNonPropagatedAttachmentsKey() -> Int:
    return global_ptr("kCVBufferNonPropagatedAttachmentsKey")


def kCVImageBufferCGColorSpaceKey() -> Int:
    return global_ptr("kCVImageBufferCGColorSpaceKey")


def kCVImageBufferICCProfileKey() -> Int:
    return global_ptr("kCVImageBufferICCProfileKey")


def kCVImageBufferYCbCrMatrixKey() -> Int:
    return global_ptr("kCVImageBufferYCbCrMatrixKey")


def kCVImageBufferYCbCrMatrix_ITU_R_709_2() -> Int:
    return global_ptr("kCVImageBufferYCbCrMatrix_ITU_R_709_2")


def kCVImageBufferYCbCrMatrix_ITU_R_601_4() -> Int:
    return global_ptr("kCVImageBufferYCbCrMatrix_ITU_R_601_4")


def kCVImageBufferYCbCrMatrix_SMPTE_240M_1995() -> Int:
    return global_ptr("kCVImageBufferYCbCrMatrix_SMPTE_240M_1995")


def kCVImageBufferYCbCrMatrix_ITU_R_2020() -> Int:
    return global_ptr("kCVImageBufferYCbCrMatrix_ITU_R_2020")


def kCVImageBufferColorPrimariesKey() -> Int:
    return global_ptr("kCVImageBufferColorPrimariesKey")


def kCVImageBufferColorPrimaries_ITU_R_709_2() -> Int:
    return global_ptr("kCVImageBufferColorPrimaries_ITU_R_709_2")


def kCVImageBufferColorPrimaries_EBU_3213() -> Int:
    return global_ptr("kCVImageBufferColorPrimaries_EBU_3213")


def kCVImageBufferColorPrimaries_SMPTE_C() -> Int:
    return global_ptr("kCVImageBufferColorPrimaries_SMPTE_C")


def kCVImageBufferColorPrimaries_DCI_P3() -> Int:
    return global_ptr("kCVImageBufferColorPrimaries_DCI_P3")


def kCVImageBufferColorPrimaries_P3_D65() -> Int:
    return global_ptr("kCVImageBufferColorPrimaries_P3_D65")


def kCVImageBufferColorPrimaries_ITU_R_2020() -> Int:
    return global_ptr("kCVImageBufferColorPrimaries_ITU_R_2020")


def kCVImageBufferTransferFunctionKey() -> Int:
    return global_ptr("kCVImageBufferTransferFunctionKey")


def kCVImageBufferTransferFunction_ITU_R_709_2() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_ITU_R_709_2")


def kCVImageBufferTransferFunction_SMPTE_240M_1995() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_SMPTE_240M_1995")


def kCVImageBufferTransferFunction_UseGamma() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_UseGamma")


def kCVImageBufferTransferFunction_EBU_3213() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_EBU_3213")


def kCVImageBufferTransferFunction_SMPTE_C() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_SMPTE_C")


def kCVImageBufferTransferFunction_sRGB() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_sRGB")


def kCVImageBufferTransferFunction_ITU_R_2020() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_ITU_R_2020")


def kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ")


def kCVImageBufferTransferFunction_ITU_R_2100_HLG() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_ITU_R_2100_HLG")


def kCVImageBufferTransferFunction_Linear() -> Int:
    return global_ptr("kCVImageBufferTransferFunction_Linear")


def kCVImageBufferMasteringDisplayColorVolumeKey() -> Int:
    return global_ptr("kCVImageBufferMasteringDisplayColorVolumeKey")


def kCVImageBufferContentLightLevelInfoKey() -> Int:
    return global_ptr("kCVImageBufferContentLightLevelInfoKey")


def kCVPixelBufferPixelFormatTypeKey() -> Int:
    return global_ptr("kCVPixelBufferPixelFormatTypeKey")


def kCVPixelBufferMemoryAllocatorKey() -> Int:
    return global_ptr("kCVPixelBufferMemoryAllocatorKey")


def kCVPixelBufferWidthKey() -> Int:
    return global_ptr("kCVPixelBufferWidthKey")


def kCVPixelBufferHeightKey() -> Int:
    return global_ptr("kCVPixelBufferHeightKey")


def kCVPixelBufferBytesPerRowAlignmentKey() -> Int:
    return global_ptr("kCVPixelBufferBytesPerRowAlignmentKey")


def kCVPixelBufferCGBitmapContextCompatibilityKey() -> Int:
    return global_ptr("kCVPixelBufferCGBitmapContextCompatibilityKey")


def kCVPixelBufferCGImageCompatibilityKey() -> Int:
    return global_ptr("kCVPixelBufferCGImageCompatibilityKey")


def kCVPixelBufferPlaneAlignmentKey() -> Int:
    return global_ptr("kCVPixelBufferPlaneAlignmentKey")


def kCVPixelBufferIOSurfacePropertiesKey() -> Int:
    return global_ptr("kCVPixelBufferIOSurfacePropertiesKey")


def kCVPixelBufferMetalCompatibilityKey() -> Int:
    return global_ptr("kCVPixelBufferMetalCompatibilityKey")


def kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey() -> Int:
    return global_ptr("kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey")


def kCVMetalTextureUsage() -> Int:
    return global_ptr("kCVMetalTextureUsage")


def kCVMetalTextureStorageMode() -> Int:
    return global_ptr("kCVMetalTextureStorageMode")


def kCVMetalTextureCacheMaximumTextureAgeKey() -> Int:
    return global_ptr("kCVMetalTextureCacheMaximumTextureAgeKey")


def CVGetCurrentHostTime() -> UInt64:
    return cfn[def() thin abi("C") -> UInt64]("CVGetCurrentHostTime")()


def CVGetHostClockFrequency() -> Float64:
    return cfn[def() thin abi("C") -> Float64]("CVGetHostClockFrequency")()


def CVGetHostClockMinimumTimeDelta() -> UInt32:
    return cfn[def() thin abi("C") -> UInt32]("CVGetHostClockMinimumTimeDelta")()


def CVBufferSetAttachment(buffer: Int, key: Int, value: Int, attachment_mode: CVAttachmentMode):
    cfn[def(Int, Int, Int, CVAttachmentMode) thin abi("C") -> None]("CVBufferSetAttachment")(buffer, key, value, attachment_mode)


def CVBufferRemoveAttachment(buffer: Int, key: Int):
    cfn[def(Int, Int) thin abi("C") -> None]("CVBufferRemoveAttachment")(buffer, key)


def CVBufferRemoveAllAttachments(buffer: Int):
    cfn[def(Int) thin abi("C") -> None]("CVBufferRemoveAllAttachments")(buffer)


def CVBufferSetAttachments(buffer: Int, the_attachments: Int, attachment_mode: CVAttachmentMode):
    cfn[def(Int, Int, CVAttachmentMode) thin abi("C") -> None]("CVBufferSetAttachments")(buffer, the_attachments, attachment_mode)


def CVBufferPropagateAttachments(source_buffer: Int, destination_buffer: Int):
    cfn[def(Int, Int) thin abi("C") -> None]("CVBufferPropagateAttachments")(source_buffer, destination_buffer)


def CVBufferCopyAttachments(buffer: Int, attachment_mode: CVAttachmentMode) -> Int:
    return cfn[def(Int, CVAttachmentMode) thin abi("C") -> Int]("CVBufferCopyAttachments")(buffer, attachment_mode)


def CVBufferCopyAttachment(buffer: Int, key: Int, attachment_mode: Int) -> Int:
    return cfn[def(Int, Int, Int) thin abi("C") -> Int]("CVBufferCopyAttachment")(buffer, key, attachment_mode)


def CVBufferHasAttachment(buffer: Int, key: Int) -> UInt8:
    return cfn[def(Int, Int) thin abi("C") -> UInt8]("CVBufferHasAttachment")(buffer, key)


def CVYCbCrMatrixGetIntegerCodePointForString(y_cb_cr_matrix_string: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("CVYCbCrMatrixGetIntegerCodePointForString")(y_cb_cr_matrix_string)


def CVColorPrimariesGetIntegerCodePointForString(color_primaries_string: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("CVColorPrimariesGetIntegerCodePointForString")(color_primaries_string)


def CVTransferFunctionGetIntegerCodePointForString(transfer_function_string: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("CVTransferFunctionGetIntegerCodePointForString")(transfer_function_string)


def CVImageBufferGetEncodedSize(image_buffer: Int) -> CGSize:
    return cfn[def(Int) thin abi("C") -> CGSize]("CVImageBufferGetEncodedSize")(image_buffer)


def CVImageBufferGetDisplaySize(image_buffer: Int) -> CGSize:
    return cfn[def(Int) thin abi("C") -> CGSize]("CVImageBufferGetDisplaySize")(image_buffer)


def CVImageBufferGetCleanRect(image_buffer: Int) -> CGRect:
    return cfn[def(Int) thin abi("C") -> CGRect]("CVImageBufferGetCleanRect")(image_buffer)


def CVImageBufferGetColorSpace(image_buffer: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CVImageBufferGetColorSpace")(image_buffer)


def CVImageBufferCreateColorSpaceFromAttachments(attachments: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CVImageBufferCreateColorSpaceFromAttachments")(attachments)


def CVPixelBufferGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CVPixelBufferGetTypeID")()


def CVPixelBufferCreate(allocator: Int, width: UInt, height: UInt, pixel_format_type: UInt32, pixel_buffer_attributes: Int, pixel_buffer_out: Int) -> Int32:
    return cfn[def(Int, UInt, UInt, UInt32, Int, Int) thin abi("C") -> Int32]("CVPixelBufferCreate")(allocator, width, height, pixel_format_type, pixel_buffer_attributes, pixel_buffer_out)


def CVPixelBufferCreateWithBytes(allocator: Int, width: UInt, height: UInt, pixel_format_type: UInt32, base_address: Int, bytes_per_row: UInt, release_callback: CVPixelBufferReleaseBytesCallback, release_ref_con: Int, pixel_buffer_attributes: Int, pixel_buffer_out: Int) -> Int32:
    return cfn[def(Int, UInt, UInt, UInt32, Int, UInt, CVPixelBufferReleaseBytesCallback, Int, Int, Int) thin abi("C") -> Int32]("CVPixelBufferCreateWithBytes")(allocator, width, height, pixel_format_type, base_address, bytes_per_row, release_callback, release_ref_con, pixel_buffer_attributes, pixel_buffer_out)


def CVPixelBufferCreateWithPlanarBytes(allocator: Int, width: UInt, height: UInt, pixel_format_type: UInt32, data_ptr: Int, data_size: UInt, number_of_planes: UInt, plane_base_address: Int, plane_width: Int, plane_height: Int, plane_bytes_per_row: Int, release_callback: CVPixelBufferReleasePlanarBytesCallback, release_ref_con: Int, pixel_buffer_attributes: Int, pixel_buffer_out: Int) -> Int32:
    return cfn[def(Int, UInt, UInt, UInt32, Int, UInt, UInt, Int, Int, Int, Int, CVPixelBufferReleasePlanarBytesCallback, Int, Int, Int) thin abi("C") -> Int32]("CVPixelBufferCreateWithPlanarBytes")(allocator, width, height, pixel_format_type, data_ptr, data_size, number_of_planes, plane_base_address, plane_width, plane_height, plane_bytes_per_row, release_callback, release_ref_con, pixel_buffer_attributes, pixel_buffer_out)


def CVPixelBufferLockBaseAddress(pixel_buffer: Int, lock_flags: CVPixelBufferLockFlags) -> Int32:
    return cfn[def(Int, CVPixelBufferLockFlags) thin abi("C") -> Int32]("CVPixelBufferLockBaseAddress")(pixel_buffer, lock_flags)


def CVPixelBufferUnlockBaseAddress(pixel_buffer: Int, unlock_flags: CVPixelBufferLockFlags) -> Int32:
    return cfn[def(Int, CVPixelBufferLockFlags) thin abi("C") -> Int32]("CVPixelBufferUnlockBaseAddress")(pixel_buffer, unlock_flags)


def CVPixelBufferGetWidth(pixel_buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CVPixelBufferGetWidth")(pixel_buffer)


def CVPixelBufferGetHeight(pixel_buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CVPixelBufferGetHeight")(pixel_buffer)


def CVPixelBufferGetPixelFormatType(pixel_buffer: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("CVPixelBufferGetPixelFormatType")(pixel_buffer)


def CVPixelBufferGetBaseAddress(pixel_buffer: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CVPixelBufferGetBaseAddress")(pixel_buffer)


def CVPixelBufferGetBytesPerRow(pixel_buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CVPixelBufferGetBytesPerRow")(pixel_buffer)


def CVPixelBufferGetDataSize(pixel_buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CVPixelBufferGetDataSize")(pixel_buffer)


def CVPixelBufferIsPlanar(pixel_buffer: Int) -> UInt8:
    return cfn[def(Int) thin abi("C") -> UInt8]("CVPixelBufferIsPlanar")(pixel_buffer)


def CVPixelBufferGetPlaneCount(pixel_buffer: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CVPixelBufferGetPlaneCount")(pixel_buffer)


def CVPixelBufferGetWidthOfPlane(pixel_buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("CVPixelBufferGetWidthOfPlane")(pixel_buffer, plane_index)


def CVPixelBufferGetHeightOfPlane(pixel_buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("CVPixelBufferGetHeightOfPlane")(pixel_buffer, plane_index)


def CVPixelBufferGetBaseAddressOfPlane(pixel_buffer: Int, plane_index: UInt) -> Int:
    return cfn[def(Int, UInt) thin abi("C") -> Int]("CVPixelBufferGetBaseAddressOfPlane")(pixel_buffer, plane_index)


def CVPixelBufferGetBytesPerRowOfPlane(pixel_buffer: Int, plane_index: UInt) -> UInt:
    return cfn[def(Int, UInt) thin abi("C") -> UInt]("CVPixelBufferGetBytesPerRowOfPlane")(pixel_buffer, plane_index)


def CVPixelBufferGetExtendedPixels(pixel_buffer: Int, extra_columns_on_left: Int, extra_columns_on_right: Int, extra_rows_on_top: Int, extra_rows_on_bottom: Int):
    cfn[def(Int, Int, Int, Int, Int) thin abi("C") -> None]("CVPixelBufferGetExtendedPixels")(pixel_buffer, extra_columns_on_left, extra_columns_on_right, extra_rows_on_top, extra_rows_on_bottom)


def CVPixelBufferGetIOSurface(pixel_buffer: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CVPixelBufferGetIOSurface")(pixel_buffer)


def CVPixelBufferCreateWithIOSurface(allocator: Int, surface: Int, pixel_buffer_attributes: Int, pixel_buffer_out: Int) -> Int32:
    return cfn[def(Int, Int, Int, Int) thin abi("C") -> Int32]("CVPixelBufferCreateWithIOSurface")(allocator, surface, pixel_buffer_attributes, pixel_buffer_out)


def CVMetalTextureGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CVMetalTextureGetTypeID")()


def CVMetalTextureGetTexture(image: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CVMetalTextureGetTexture")(image)


def CVMetalTextureIsFlipped(image: Int) -> UInt8:
    return cfn[def(Int) thin abi("C") -> UInt8]("CVMetalTextureIsFlipped")(image)


def CVMetalTextureCacheGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CVMetalTextureCacheGetTypeID")()


def CVMetalTextureCacheCreate(allocator: Int, cache_attributes: Int, metal_device: Int, texture_attributes: Int, cache_out: Int) -> Int32:
    return cfn[def(Int, Int, Int, Int, Int) thin abi("C") -> Int32]("CVMetalTextureCacheCreate")(allocator, cache_attributes, metal_device, texture_attributes, cache_out)


def CVMetalTextureCacheCreateTextureFromImage(allocator: Int, texture_cache: Int, source_image: Int, texture_attributes: Int, pixel_format: MTLPixelFormat, width: UInt, height: UInt, plane_index: UInt, texture_out: Int) -> Int32:
    return cfn[def(Int, Int, Int, Int, MTLPixelFormat, UInt, UInt, UInt, Int) thin abi("C") -> Int32]("CVMetalTextureCacheCreateTextureFromImage")(allocator, texture_cache, source_image, texture_attributes, pixel_format, width, height, plane_index, texture_out)


def CVMetalTextureCacheFlush(texture_cache: Int, options: UInt64):
    cfn[def(Int, UInt64) thin abi("C") -> None]("CVMetalTextureCacheFlush")(texture_cache, options)


def CVDisplayLinkGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CVDisplayLinkGetTypeID")()


def CVDisplayLinkCreateWithCGDisplays(display_array: Int, count: Int, display_link_out: Int) -> Int32:
    return cfn[def(Int, Int, Int) thin abi("C") -> Int32]("CVDisplayLinkCreateWithCGDisplays")(display_array, count, display_link_out)


def CVDisplayLinkCreateWithCGDisplay(display_id: UInt32, display_link_out: Int) -> Int32:
    return cfn[def(UInt32, Int) thin abi("C") -> Int32]("CVDisplayLinkCreateWithCGDisplay")(display_id, display_link_out)


def CVDisplayLinkCreateWithActiveCGDisplays(display_link_out: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("CVDisplayLinkCreateWithActiveCGDisplays")(display_link_out)


def CVDisplayLinkSetCurrentCGDisplay(display_link: Int, display_id: UInt32) -> Int32:
    return cfn[def(Int, UInt32) thin abi("C") -> Int32]("CVDisplayLinkSetCurrentCGDisplay")(display_link, display_id)


def CVDisplayLinkGetCurrentCGDisplay(display_link: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("CVDisplayLinkGetCurrentCGDisplay")(display_link)


def CVDisplayLinkSetOutputCallback(display_link: Int, callback: CVDisplayLinkOutputCallback, user_info: Int) -> Int32:
    return cfn[def(Int, CVDisplayLinkOutputCallback, Int) thin abi("C") -> Int32]("CVDisplayLinkSetOutputCallback")(display_link, callback, user_info)


def CVDisplayLinkStart(display_link: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("CVDisplayLinkStart")(display_link)


def CVDisplayLinkStop(display_link: Int) -> Int32:
    return cfn[def(Int) thin abi("C") -> Int32]("CVDisplayLinkStop")(display_link)


def CVDisplayLinkGetNominalOutputVideoRefreshPeriod(display_link: Int) -> CVTime:
    return cfn[def(Int) thin abi("C") -> CVTime]("CVDisplayLinkGetNominalOutputVideoRefreshPeriod")(display_link)


def CVDisplayLinkGetOutputVideoLatency(display_link: Int) -> CVTime:
    return cfn[def(Int) thin abi("C") -> CVTime]("CVDisplayLinkGetOutputVideoLatency")(display_link)


def CVDisplayLinkGetActualOutputVideoRefreshPeriod(display_link: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CVDisplayLinkGetActualOutputVideoRefreshPeriod")(display_link)


def CVDisplayLinkIsRunning(display_link: Int) -> UInt8:
    return cfn[def(Int) thin abi("C") -> UInt8]("CVDisplayLinkIsRunning")(display_link)


def CVDisplayLinkGetCurrentTime(display_link: Int, out_time: Int) -> Int32:
    return cfn[def(Int, Int) thin abi("C") -> Int32]("CVDisplayLinkGetCurrentTime")(display_link, out_time)


def CVDisplayLinkTranslateTime(display_link: Int, in_time: Int, out_time: Int) -> Int32:
    return cfn[def(Int, Int, Int) thin abi("C") -> Int32]("CVDisplayLinkTranslateTime")(display_link, in_time, out_time)


