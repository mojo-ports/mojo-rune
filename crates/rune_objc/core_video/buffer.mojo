# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_video/buffer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_video/buffer.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef, CfStatusResult)
from rune_objc.cf.string import (CFString)
from rune_objc.cf.sys import (CFType, kCFAllocatorDefault)
from rune_objc.cf.values import (CFDictionary)
from rune_objc.core_graphics.wrappers import (CGColorSpace)
from rune_objc.core_video.sys import (CVBufferCopyAttachment, CVBufferCopyAttachments, CVBufferHasAttachment, CVBufferPropagateAttachments, CVBufferRemoveAllAttachments, CVBufferRemoveAttachment, CVBufferSetAttachment, CVBufferSetAttachments, CVColorPrimariesGetIntegerCodePointForString, CVGetCurrentHostTime, CVGetHostClockFrequency, CVGetHostClockMinimumTimeDelta, CVImageBufferCreateColorSpaceFromAttachments, CVImageBufferGetCleanRect, CVImageBufferGetColorSpace, CVImageBufferGetDisplaySize, CVImageBufferGetEncodedSize, CVPixelBufferCreate, CVPixelBufferCreateWithBytes, CVPixelBufferCreateWithIOSurface, CVPixelBufferCreateWithPlanarBytes, CVPixelBufferGetBaseAddress, CVPixelBufferGetBaseAddressOfPlane, CVPixelBufferGetBytesPerRow, CVPixelBufferGetBytesPerRowOfPlane, CVPixelBufferGetDataSize, CVPixelBufferGetExtendedPixels, CVPixelBufferGetHeight, CVPixelBufferGetHeightOfPlane, CVPixelBufferGetIOSurface, CVPixelBufferGetPixelFormatType, CVPixelBufferGetPlaneCount, CVPixelBufferGetTypeID, CVPixelBufferGetWidth, CVPixelBufferGetWidthOfPlane, CVPixelBufferIsPlanar, CVPixelBufferLockBaseAddress, CVPixelBufferUnlockBaseAddress, CVTransferFunctionGetIntegerCodePointForString, CVYCbCrMatrixGetIntegerCodePointForString)
from rune_objc.core_video.types import (CVAttachmentMode, CVPixelBufferLockFlags)
from rune_objc.io_surface import (IOSurface)
from rune_objc.runtime.mod import (CGRect, CGSize, RefType, addr_of, calloc, free, peek)


@fieldwise_init
struct CVPixelBuffer(RefType):
    """Upstream `CVPixelBuffer` (derefs to `CVImageBuffer`: use `x.view[CVImageBuffer]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CVPixelBufferGetTypeID()

    @staticmethod
    def create(width: UInt, height: UInt, pixel_format_type: UInt32, attributes: Int) -> CfStatusResult[CVPixelBuffer]:
        var raw = 0
        var status = CVPixelBufferCreate(kCFAllocatorDefault(), width, height, pixel_format_type, attributes, addr_of(raw))
        return CfStatusResult[CVPixelBuffer].of(status, raw)

    @staticmethod
    def create_with_bytes(width: UInt, height: UInt, pixel_format_type: UInt32, base_address: Int, bytes_per_row: UInt, release_callback: Int, release_ref_con: Int, attributes: Int) -> CfStatusResult[CVPixelBuffer]:
        var raw = 0
        var status = CVPixelBufferCreateWithBytes(kCFAllocatorDefault(), width, height, pixel_format_type, base_address, bytes_per_row, release_callback, release_ref_con, attributes, addr_of(raw))
        return CfStatusResult[CVPixelBuffer].of(status, raw)

    @staticmethod
    def create_with_planar_bytes(width: UInt, height: UInt, pixel_format_type: UInt32, data_ptr: Int, data_size: UInt, number_of_planes: UInt, plane_base_address: Int, plane_width: Int, plane_height: Int, plane_bytes_per_row: Int, release_callback: Int, release_ref_con: Int, attributes: Int) -> CfStatusResult[CVPixelBuffer]:
        var raw = 0
        var status = CVPixelBufferCreateWithPlanarBytes(kCFAllocatorDefault(), width, height, pixel_format_type, data_ptr, data_size, number_of_planes, plane_base_address, plane_width, plane_height, plane_bytes_per_row, release_callback, release_ref_con, attributes, addr_of(raw))
        return CfStatusResult[CVPixelBuffer].of(status, raw)

    @staticmethod
    def create_with_iosurface(surface: IOSurface, attributes: Int) -> CfStatusResult[CVPixelBuffer]:
        var raw = 0
        var status = CVPixelBufferCreateWithIOSurface(kCFAllocatorDefault(), surface.as_ptr(), attributes, addr_of(raw))
        return CfStatusResult[CVPixelBuffer].of(status, raw)

    def iosurface(self) -> Optional[CfRef[IOSurface]]:
        return CfRef[IOSurface].from_get_rule(CVPixelBufferGetIOSurface(self.ptr))

    def lock_base_address(self, lock_flags: CVPixelBufferLockFlags) -> Int32:
        return CVPixelBufferLockBaseAddress(self.ptr, lock_flags)

    def unlock_base_address(self, unlock_flags: CVPixelBufferLockFlags) -> Int32:
        return CVPixelBufferUnlockBaseAddress(self.ptr, unlock_flags)

    def width(self) -> UInt:
        return CVPixelBufferGetWidth(self.ptr)

    def height(self) -> UInt:
        return CVPixelBufferGetHeight(self.ptr)

    def pixel_format_type(self) -> UInt32:
        return CVPixelBufferGetPixelFormatType(self.ptr)

    def base_address(self) -> Int:
        return CVPixelBufferGetBaseAddress(self.ptr)

    def bytes_per_row(self) -> UInt:
        return CVPixelBufferGetBytesPerRow(self.ptr)

    def data_size(self) -> UInt:
        return CVPixelBufferGetDataSize(self.ptr)

    def is_planar(self) -> Bool:
        return CVPixelBufferIsPlanar(self.ptr) != 0

    def plane_count(self) -> UInt:
        return CVPixelBufferGetPlaneCount(self.ptr)

    def width_of_plane(self, plane_index: UInt) -> Optional[UInt]:
        if plane_index >= self.plane_count():
            return None
        return CVPixelBufferGetWidthOfPlane(self.ptr, plane_index)

    def height_of_plane(self, plane_index: UInt) -> Optional[UInt]:
        if plane_index >= self.plane_count():
            return None
        return CVPixelBufferGetHeightOfPlane(self.ptr, plane_index)

    def base_address_of_plane(self, plane_index: UInt) -> Int:
        if plane_index >= self.plane_count():
            return 0
        return CVPixelBufferGetBaseAddressOfPlane(self.ptr, plane_index)

    def bytes_per_row_of_plane(self, plane_index: UInt) -> Optional[UInt]:
        if plane_index >= self.plane_count():
            return None
        return CVPixelBufferGetBytesPerRowOfPlane(self.ptr, plane_index)

    def extended_pixels(self) -> Tuple[UInt, UInt, UInt, UInt]:
        """(left, right, top, bottom)."""
        var p = calloc(4, 8)
        CVPixelBufferGetExtendedPixels(self.ptr, p, p + 8, p + 16, p + 24)
        var r = (peek[UInt](p), peek[UInt](p + 8), peek[UInt](p + 16), peek[UInt](p + 24))
        free(p)
        return r

    def as_image_buffer(self) -> CVImageBuffer:
        return CVImageBuffer(self.ptr)

    def as_buffer(self) -> CVBuffer:
        return CVBuffer(self.ptr)

    def encoded_size(self) -> CGSize:
        """Forwarded to `CVImageBuffer` (upstream `Deref`)."""
        return self.view[CVImageBuffer]().encoded_size()

    def display_size(self) -> CGSize:
        """Forwarded to `CVImageBuffer` (upstream `Deref`)."""
        return self.view[CVImageBuffer]().display_size()

    def clean_rect(self) -> CGRect:
        """Forwarded to `CVImageBuffer` (upstream `Deref`)."""
        return self.view[CVImageBuffer]().clean_rect()

    def color_space(self) -> Optional[CfRef[CGColorSpace]]:
        """Forwarded to `CVImageBuffer` (upstream `Deref`)."""
        return self.view[CVImageBuffer]().color_space()

    def set_attachment(self, key: Int, value: Int, mode: CVAttachmentMode):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().set_attachment(key, value, mode)

    def copy_attachment(self, key: Int, mode_out: Int = 0) -> Optional[CfRef[CFType]]:
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        return self.view[CVBuffer]().copy_attachment(key, mode_out)

    def copy_attachments(self, mode: CVAttachmentMode) -> Optional[CfRef[CFDictionary]]:
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        return self.view[CVBuffer]().copy_attachments(mode)

    def remove_attachment(self, key: Int):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().remove_attachment(key)

    def remove_all_attachments(self):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().remove_all_attachments()

    def set_attachments(self, attachments: CFDictionary, mode: CVAttachmentMode):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().set_attachments(attachments, mode)

    def propagate_attachments(self, destination: CVBuffer):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().propagate_attachments(destination)

    def has_attachment(self, key: CFString) -> Bool:
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        return self.view[CVBuffer]().has_attachment(key)


@fieldwise_init
struct CVImageBuffer(RefType):
    """Upstream `CVImageBuffer` (derefs to `CVBuffer`: use `x.view[CVBuffer]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def encoded_size(self) -> CGSize:
        return CVImageBufferGetEncodedSize(self.ptr)

    def display_size(self) -> CGSize:
        return CVImageBufferGetDisplaySize(self.ptr)

    def clean_rect(self) -> CGRect:
        return CVImageBufferGetCleanRect(self.ptr)

    def color_space(self) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_get_rule(CVImageBufferGetColorSpace(self.ptr))

    @staticmethod
    def create_color_space_from_attachments(attachments: CFDictionary) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_create_rule(CVImageBufferCreateColorSpaceFromAttachments(attachments.as_ptr()))

    def as_buffer(self) -> CVBuffer:
        return CVBuffer(self.ptr)

    def set_attachment(self, key: Int, value: Int, mode: CVAttachmentMode):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().set_attachment(key, value, mode)

    def copy_attachment(self, key: Int, mode_out: Int = 0) -> Optional[CfRef[CFType]]:
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        return self.view[CVBuffer]().copy_attachment(key, mode_out)

    def copy_attachments(self, mode: CVAttachmentMode) -> Optional[CfRef[CFDictionary]]:
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        return self.view[CVBuffer]().copy_attachments(mode)

    def remove_attachment(self, key: Int):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().remove_attachment(key)

    def remove_all_attachments(self):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().remove_all_attachments()

    def set_attachments(self, attachments: CFDictionary, mode: CVAttachmentMode):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().set_attachments(attachments, mode)

    def propagate_attachments(self, destination: CVBuffer):
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        self.view[CVBuffer]().propagate_attachments(destination)

    def has_attachment(self, key: CFString) -> Bool:
        """Forwarded to `CVBuffer` (upstream `Deref`)."""
        return self.view[CVBuffer]().has_attachment(key)


@fieldwise_init
struct CVBuffer(RefType):
    """Upstream `CVBuffer`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def set_attachment(self, key: Int, value: Int, mode: CVAttachmentMode):
        CVBufferSetAttachment(self.ptr, key, value, mode)

    def copy_attachment(self, key: Int, mode_out: Int = 0) -> Optional[CfRef[CFType]]:
        """`mode_out` is a `CVAttachmentMode*` (a `UInt32` slot) or 0 (upstream `Option<&mut _>`)."""
        return CfRef[CFType].from_create_rule(CVBufferCopyAttachment(self.ptr, key, mode_out))

    def copy_attachments(self, mode: CVAttachmentMode) -> Optional[CfRef[CFDictionary]]:
        return CfRef[CFDictionary].from_create_rule(CVBufferCopyAttachments(self.ptr, mode))

    def remove_attachment(self, key: Int):
        CVBufferRemoveAttachment(self.ptr, key)

    def remove_all_attachments(self):
        CVBufferRemoveAllAttachments(self.ptr)

    def set_attachments(self, attachments: CFDictionary, mode: CVAttachmentMode):
        CVBufferSetAttachments(self.ptr, attachments.as_ptr(), mode)

    def propagate_attachments(self, destination: Self):
        CVBufferPropagateAttachments(self.ptr, destination.as_ptr())

    def has_attachment(self, key: CFString) -> Bool:
        return CVBufferHasAttachment(self.ptr, key.as_ptr()) != 0


def current_host_time() -> UInt64:
    return CVGetCurrentHostTime()


def host_clock_frequency() -> Float64:
    return CVGetHostClockFrequency()


def host_clock_minimum_time_delta() -> UInt32:
    return CVGetHostClockMinimumTimeDelta()


def color_primaries_code_point(name: Int) -> Int32:
    return CVColorPrimariesGetIntegerCodePointForString(name)


def transfer_function_code_point(name: Int) -> Int32:
    return CVTransferFunctionGetIntegerCodePointForString(name)


def ycbcr_matrix_code_point(name: Int) -> Int32:
    return CVYCbCrMatrixGetIntegerCodePointForString(name)

