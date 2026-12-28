# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/image.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/image.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.color import (NSColorSpace)
from rune_objc.app_kit.enums import (NSImageResizingMode)
from rune_objc.app_kit.flags import (NSBitmapFormat)
from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.core_graphics.wrappers import (CGContext, CGImage)
from rune_objc.foundation.strings import (NSData)
from rune_objc.foundation.types import (NSEdgeInsets)
from rune_objc.macros import (alloc, maybe_borrowed, maybe_owned, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (NSRect, NSSize, ObjcObject, expect)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSImage(ObjcObject):
    """Upstream `NSImage` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_size(size: NSSize) -> Retained[NSImage]:
        return owned[Self](send[Int](alloc("NSImage"), "initWithSize:", size), "NSImage.initWithSize: failed")

    @staticmethod
    def with_data(data: NSData) -> Optional[Retained[NSImage]]:
        return maybe_owned[Self](send[Int](alloc("NSImage"), "initWithData:", data.as_ptr()))

    @staticmethod
    def by_referencing_file(file_name: NSString) -> Optional[Retained[NSImage]]:
        return maybe_owned[Self](send[Int](alloc("NSImage"), "initByReferencingFile:", file_name.as_objc_ptr()))

    @staticmethod
    def with_cg_image(cg_image: CGImage, size: NSSize) -> Retained[NSImage]:
        return owned[Self](send[Int](alloc("NSImage"), "initWithCGImage:size:", cg_image.as_ptr(), size), "NSImage.initWithCGImage:size: failed")

    def size(self) -> NSSize:
        return send[NSSize](self.ptr, "size")

    def set_template(self, is_template: Bool):
        send_v(self.ptr, "setTemplate:", is_template)

    def is_template(self) -> Bool:
        return send[Bool](self.ptr, "isTemplate")

    def resizing_mode(self) -> NSImageResizingMode:
        return send[NSImageResizingMode](self.ptr, "resizingMode")

    def set_resizing_mode(self, mode: NSImageResizingMode):
        send_v(self.ptr, "setResizingMode:", mode)

    def cap_insets(self) -> NSEdgeInsets:
        return send[NSEdgeInsets](self.ptr, "capInsets")

    def set_cap_insets(self, insets: NSEdgeInsets):
        send_v(self.ptr, "setCapInsets:", insets)

    def add_representation(self, rep: NSImageRep):
        send_v(self.ptr, "addRepresentation:", rep.as_ptr())

    def draw_in_rect(self, rect: NSRect):
        send_v(self.ptr, "drawInRect:", rect)


@fieldwise_init
struct NSImageRep(ObjcObject):
    """Upstream `NSImageRep` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def pixels_wide(self) -> Int:
        return send[Int](self.ptr, "pixelsWide")

    def pixels_high(self) -> Int:
        return send[Int](self.ptr, "pixelsHigh")


@fieldwise_init
struct NSBitmapImageRep(ObjcObject):
    """Upstream `NSBitmapImageRep` (derefs to `NSImageRep`: use `x.view[NSImageRep]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_data(data: NSData) -> Optional[Retained[NSBitmapImageRep]]:
        return maybe_borrowed[Self](send[Int](require_class("NSBitmapImageRep"), "imageRepWithData:", data.as_ptr()))

    @staticmethod
    def with_bitmap_data_planes(planes: Int, width: Int, height: Int, bits_per_sample: Int, samples_per_pixel: Int, has_alpha: Bool, is_planar: Bool, color_space_name: NSString, bytes_per_row: Int, bits_per_pixel: Int) -> Optional[Retained[NSBitmapImageRep]]:
        return maybe_owned[Self](send[Int](alloc("NSBitmapImageRep"), "initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bytesPerRow:bitsPerPixel:", planes, width, height, bits_per_sample, samples_per_pixel, has_alpha, is_planar, color_space_name.as_objc_ptr(), bytes_per_row, bits_per_pixel))

    @staticmethod
    def with_bitmap_data_planes_format(planes: Int, width: Int, height: Int, bits_per_sample: Int, samples_per_pixel: Int, has_alpha: Bool, is_planar: Bool, color_space_name: NSString, bitmap_format: NSBitmapFormat, bytes_per_row: Int, bits_per_pixel: Int) -> Optional[Retained[NSBitmapImageRep]]:
        return maybe_owned[Self](send[Int](alloc("NSBitmapImageRep"), "initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bitmapFormat:bytesPerRow:bitsPerPixel:", planes, width, height, bits_per_sample, samples_per_pixel, has_alpha, is_planar, color_space_name.as_objc_ptr(), bitmap_format, bytes_per_row, bits_per_pixel))

    def bitmap_data(self) -> Int:
        return send[Int](self.ptr, "bitmapData")

    def tiff_representation(self) -> Optional[Retained[NSData]]:
        return maybe_borrowed[NSData](send[Int](self.ptr, "TIFFRepresentation"))

    def by_retagging_with_color_space(self, new_space: NSColorSpace) -> Optional[Retained[NSBitmapImageRep]]:
        return maybe_borrowed[Self](send[Int](self.ptr, "bitmapImageRepByRetaggingWithColorSpace:", new_space.as_ptr()))

    def pixels_wide(self) -> Int:
        """Forwarded to `NSImageRep` (upstream `Deref`)."""
        return self.view[NSImageRep]().pixels_wide()

    def pixels_high(self) -> Int:
        """Forwarded to `NSImageRep` (upstream `Deref`)."""
        return self.view[NSImageRep]().pixels_high()


@fieldwise_init
struct NSGraphicsContext(ObjcObject):
    """Upstream `NSGraphicsContext` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_bitmap_image_rep(bitmap_rep: NSBitmapImageRep) -> Optional[Retained[NSGraphicsContext]]:
        return maybe_borrowed[Self](send[Int](require_class("NSGraphicsContext"), "graphicsContextWithBitmapImageRep:", bitmap_rep.as_ptr()))

    @staticmethod
    def set_current_context(context: Int):
        send_v(require_class("NSGraphicsContext"), "setCurrentContext:", context)

    @staticmethod
    def save_graphics_state():
        send_v(require_class("NSGraphicsContext"), "saveGraphicsState")

    @staticmethod
    def restore_graphics_state():
        send_v(require_class("NSGraphicsContext"), "restoreGraphicsState")

    def flush_graphics(self):
        send_v(self.ptr, "flushGraphics")

    def cg_context(self) -> CfRef[CGContext]:
        return expect(CfRef[CGContext].from_get_rule(send[Int](self.ptr, "CGContext")), "NSGraphicsContext.CGContext returned NULL")

