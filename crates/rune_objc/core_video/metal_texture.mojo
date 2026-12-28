# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_video/metal_texture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_video/metal_texture.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef, CfStatusResult)
from rune_objc.cf.string import (CFString)
from rune_objc.cf.sys import (CFType, kCFAllocatorDefault)
from rune_objc.cf.values import (CFDictionary)
from rune_objc.core_graphics.wrappers import (CGColorSpace)
from rune_objc.core_video.buffer import (CVBuffer, CVImageBuffer)
from rune_objc.core_video.sys import (CVMetalTextureCacheCreate, CVMetalTextureCacheCreateTextureFromImage, CVMetalTextureCacheFlush, CVMetalTextureCacheGetTypeID, CVMetalTextureGetTexture, CVMetalTextureGetTypeID, CVMetalTextureIsFlipped)
from rune_objc.core_video.types import (CVAttachmentMode)
from rune_objc.macros import (maybe_borrowed)
from rune_objc.metal.device import (MTLDevice)
from rune_objc.metal.formats import (MTLPixelFormat)
from rune_objc.metal.resources import (MTLTexture)
from rune_objc.retained import (Retained)
from rune_objc.runtime.mod import (CGRect, CGSize, RefType, addr_of)


@fieldwise_init
struct CVMetalTexture(RefType):
    """Upstream `CVMetalTexture` (derefs to `CVImageBuffer`: use `x.view[CVImageBuffer]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CVMetalTextureGetTypeID()

    def texture(self) -> Optional[OwnedCVMetalTexture]:
        var tex = maybe_borrowed[MTLTexture](CVMetalTextureGetTexture(self.ptr))
        if not tex:
            return None
        var cv = CfRef[CVMetalTexture].from_get_rule(self.ptr)
        if not cv:
            return None
        return OwnedCVMetalTexture(tex.take(), cv.take())

    def texture_unretained(self) -> Optional[Retained[MTLTexture]]:
        return maybe_borrowed[MTLTexture](CVMetalTextureGetTexture(self.ptr))

    def is_flipped(self) -> Bool:
        return CVMetalTextureIsFlipped(self.ptr) != 0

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
struct CVMetalTextureCache(RefType):
    """Upstream `CVMetalTextureCache`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def cf_type_id() -> UInt:
        return CVMetalTextureCacheGetTypeID()

    @staticmethod
    def create(metal_device: MTLDevice, cache_attributes: Int, texture_attributes: Int) -> CfStatusResult[CVMetalTextureCache]:
        var raw = 0
        var status = CVMetalTextureCacheCreate(kCFAllocatorDefault(), cache_attributes, metal_device.as_ptr(), texture_attributes, addr_of(raw))
        return CfStatusResult[CVMetalTextureCache].of(status, raw)

    def create_texture_from_image(self, source_image: CVImageBuffer, texture_attributes: Int, pixel_format: MTLPixelFormat, width: UInt, height: UInt, plane_index: UInt) -> CfStatusResult[CVMetalTexture]:
        var raw = 0
        var status = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault(), self.ptr, source_image.as_ptr(), texture_attributes, pixel_format, width, height, plane_index, addr_of(raw))
        return CfStatusResult[CVMetalTexture].of(status, raw)

    def flush(self, options: UInt64):
        CVMetalTextureCacheFlush(self.ptr, options)


def metal_texture_type_id() -> UInt:
    return CVMetalTexture.cf_type_id()


struct OwnedCVMetalTexture(Copyable, Movable):
    """A Metal texture plus the `CVMetalTexture` that backs it (upstream `OwnedCVMetalTexture`)."""

    var texture_: Retained[MTLTexture]
    var cv_texture_: CfRef[CVMetalTexture]

    def __init__(out self, var texture: Retained[MTLTexture], var cv_texture: CfRef[CVMetalTexture]):
        self.texture_ = texture^
        self.cv_texture_ = cv_texture^

    def texture(self) -> MTLTexture:
        return self.texture_[]

    def retained_texture(self) -> Retained[MTLTexture]:
        return self.texture_.copy()

    def cv_texture(self) -> CfRef[CVMetalTexture]:
        return self.cv_texture_.copy()

    def is_flipped(self) -> Bool:
        return self.cv_texture_[].is_flipped()

    def into_parts(deinit self) -> Tuple[CfRef[CVMetalTexture], Retained[MTLTexture]]:
        return (self.cv_texture_^, self.texture_^)

