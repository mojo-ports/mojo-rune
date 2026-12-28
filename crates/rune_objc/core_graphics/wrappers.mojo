# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_graphics/wrappers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_graphics/wrappers.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (CFString)
from rune_objc.cf.values import (CFArray, CFData)
from rune_objc.core_graphics.sys import (CGAssociateMouseAndMouseCursorPosition, CGBitmapContextCreate, CGBitmapContextCreateImage, CGColorCreate, CGColorCreateGenericRGB, CGColorCreateSRGB, CGColorEqualToColor, CGColorGetColorSpace, CGColorGetComponents, CGColorGetNumberOfComponents, CGColorSpaceCreateDeviceGray, CGColorSpaceCreateDeviceRGB, CGColorSpaceCreateWithName, CGColorSpaceGetModel, CGColorSpaceGetName, CGColorSpaceGetNumberOfComponents, CGColorSpaceIsWideGamutRGB, CGContextClearRect, CGContextDrawImage, CGContextFlush, CGContextRestoreGState, CGContextSaveGState, CGContextScaleCTM, CGContextSetAllowsFontSmoothing, CGContextSetGrayFillColor, CGContextSetRGBFillColor, CGContextSetShouldAntialias, CGContextSetShouldSmoothFonts, CGContextTranslateCTM, CGDataProviderCreateWithCFData, CGDisplayCopyAllDisplayModes, CGDisplayCopyDisplayMode, CGDisplayFade, CGDisplayModeCopyPixelEncoding, CGDisplayModeGetHeight, CGDisplayModeGetIOFlags, CGDisplayModeGetPixelHeight, CGDisplayModeGetPixelWidth, CGDisplayModeGetRefreshRate, CGDisplayModeGetWidth, CGImageCreate, CGImageGetAlphaInfo, CGImageGetBitmapInfo, CGImageGetBitsPerComponent, CGImageGetBitsPerPixel, CGImageGetBytesPerRow, CGImageGetColorSpace, CGImageGetHeight, CGImageGetWidth, kCGColorSpaceDisplayP3, kCGColorSpaceExtendedLinearSRGB, kCGColorSpaceExtendedSRGB, kCGColorSpaceSRGB)
from rune_objc.core_graphics.types import (CGBitmapInfo, CGColorRenderingIntent, CGColorSpaceModel, CGDisplayBlendFraction, CGDisplayFadeInterval, CGDisplayFadeReservationToken, CGError, CGImageAlphaInfo)
from rune_objc.runtime.mod import (CGRect, RefType)


@fieldwise_init
struct CGColorSpace(RefType):
    """Upstream `CGColorSpace`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new_device_gray() -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_create_rule(CGColorSpaceCreateDeviceGray())

    @staticmethod
    def new_device_rgb() -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_create_rule(CGColorSpaceCreateDeviceRGB())

    @staticmethod
    def with_name(name: Int) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_create_rule(CGColorSpaceCreateWithName(name))

    @staticmethod
    def srgb() -> Optional[CfRef[CGColorSpace]]:
        return CGColorSpace.with_name(kCGColorSpaceSRGB())

    @staticmethod
    def display_p3() -> Optional[CfRef[CGColorSpace]]:
        return CGColorSpace.with_name(kCGColorSpaceDisplayP3())

    @staticmethod
    def extended_srgb() -> Optional[CfRef[CGColorSpace]]:
        return CGColorSpace.with_name(kCGColorSpaceExtendedSRGB())

    @staticmethod
    def extended_linear_srgb() -> Optional[CfRef[CGColorSpace]]:
        return CGColorSpace.with_name(kCGColorSpaceExtendedLinearSRGB())

    def name(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_get_rule(CGColorSpaceGetName(self.ptr))

    def number_of_components(self) -> UInt:
        return CGColorSpaceGetNumberOfComponents(self.ptr)

    def model(self) -> CGColorSpaceModel:
        return CGColorSpaceGetModel(self.ptr)

    def is_wide_gamut_rgb(self) -> Bool:
        return CGColorSpaceIsWideGamutRGB(self.ptr)


@fieldwise_init
struct CGColor(RefType):
    """Upstream `CGColor`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new(space: Int, components: Int) -> Optional[CfRef[CGColor]]:
        return CfRef[CGColor].from_create_rule(CGColorCreate(space, components))

    @staticmethod
    def new_srgb(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Optional[CfRef[CGColor]]:
        return CfRef[CGColor].from_create_rule(CGColorCreateSRGB(red, green, blue, alpha))

    @staticmethod
    def new_generic_rgb(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Optional[CfRef[CGColor]]:
        return CfRef[CGColor].from_create_rule(CGColorCreateGenericRGB(red, green, blue, alpha))

    def number_of_components(self) -> UInt:
        return CGColorGetNumberOfComponents(self.ptr)

    def components(self) -> Int:
        return CGColorGetComponents(self.ptr)

    def color_space(self) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_get_rule(CGColorGetColorSpace(self.ptr))

    def equal_to_color(self, other: Self) -> Bool:
        return CGColorEqualToColor(self.ptr, other.as_ptr())


@fieldwise_init
struct CGDataProvider(RefType):
    """Upstream `CGDataProvider`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_cf_data(data: CFData) -> Optional[CfRef[CGDataProvider]]:
        return CfRef[CGDataProvider].from_create_rule(CGDataProviderCreateWithCFData(data.as_ptr()))


@fieldwise_init
struct CGImage(RefType):
    """Upstream `CGImage`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new(width: UInt, height: UInt, bits_per_component: UInt, bits_per_pixel: UInt, bytes_per_row: UInt, space: Int, bitmap_info: CGBitmapInfo, provider: Int, decode: Int, should_interpolate: Bool, intent: CGColorRenderingIntent) -> Optional[CfRef[CGImage]]:
        return CfRef[CGImage].from_create_rule(CGImageCreate(width, height, bits_per_component, bits_per_pixel, bytes_per_row, space, bitmap_info, provider, decode, should_interpolate, intent))

    def width(self) -> UInt:
        return CGImageGetWidth(self.ptr)

    def height(self) -> UInt:
        return CGImageGetHeight(self.ptr)

    def bits_per_component(self) -> UInt:
        return CGImageGetBitsPerComponent(self.ptr)

    def bits_per_pixel(self) -> UInt:
        return CGImageGetBitsPerPixel(self.ptr)

    def bytes_per_row(self) -> UInt:
        return CGImageGetBytesPerRow(self.ptr)

    def color_space(self) -> Optional[CfRef[CGColorSpace]]:
        return CfRef[CGColorSpace].from_get_rule(CGImageGetColorSpace(self.ptr))

    def alpha_info(self) -> CGImageAlphaInfo:
        return CGImageGetAlphaInfo(self.ptr)

    def bitmap_info(self) -> CGBitmapInfo:
        return CGImageGetBitmapInfo(self.ptr)


@fieldwise_init
struct CGContext(RefType):
    """Upstream `CGContext`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new_bitmap(data: Int, width: UInt, height: UInt, bits_per_component: UInt, bytes_per_row: UInt, space: Int, bitmap_info: UInt32) -> Optional[CfRef[CGContext]]:
        return CfRef[CGContext].from_create_rule(CGBitmapContextCreate(data, width, height, bits_per_component, bytes_per_row, space, bitmap_info))

    def create_image(self) -> Optional[CfRef[CGImage]]:
        return CfRef[CGImage].from_create_rule(CGBitmapContextCreateImage(self.ptr))

    def set_should_antialias(self, should_antialias: Bool):
        CGContextSetShouldAntialias(self.ptr, should_antialias)

    def set_allows_font_smoothing(self, allows_font_smoothing: Bool):
        CGContextSetAllowsFontSmoothing(self.ptr, allows_font_smoothing)

    def set_should_smooth_fonts(self, should_smooth_fonts: Bool):
        CGContextSetShouldSmoothFonts(self.ptr, should_smooth_fonts)

    def set_gray_fill_color(self, gray: Float64, alpha: Float64):
        CGContextSetGrayFillColor(self.ptr, gray, alpha)

    def set_rgb_fill_color(self, red: Float64, green: Float64, blue: Float64, alpha: Float64):
        CGContextSetRGBFillColor(self.ptr, red, green, blue, alpha)

    def draw_image(self, rect: CGRect, image: Int):
        CGContextDrawImage(self.ptr, rect, image)

    def clear_rect(self, rect: CGRect):
        CGContextClearRect(self.ptr, rect)

    def save_gstate(self):
        CGContextSaveGState(self.ptr)

    def restore_gstate(self):
        CGContextRestoreGState(self.ptr)

    def translate_ctm(self, tx: Float64, ty: Float64):
        CGContextTranslateCTM(self.ptr, tx, ty)

    def scale_ctm(self, sx: Float64, sy: Float64):
        CGContextScaleCTM(self.ptr, sx, sy)

    def flush(self):
        CGContextFlush(self.ptr)


@fieldwise_init
struct CGDisplayMode(RefType):
    """Upstream `CGDisplayMode`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def width(self) -> UInt:
        return CGDisplayModeGetWidth(self.ptr)

    def height(self) -> UInt:
        return CGDisplayModeGetHeight(self.ptr)

    def pixel_width(self) -> UInt:
        return CGDisplayModeGetPixelWidth(self.ptr)

    def pixel_height(self) -> UInt:
        return CGDisplayModeGetPixelHeight(self.ptr)

    def refresh_rate(self) -> Float64:
        return CGDisplayModeGetRefreshRate(self.ptr)

    def pixel_encoding(self) -> Optional[CfRef[CFString]]:
        return CfRef[CFString].from_create_rule(CGDisplayModeCopyPixelEncoding(self.ptr))

    def io_flags(self) -> UInt32:
        return CGDisplayModeGetIOFlags(self.ptr)


def copy_display_mode(display: UInt32) -> Optional[CfRef[CGDisplayMode]]:
    return CfRef[CGDisplayMode].from_create_rule(CGDisplayCopyDisplayMode(display))


def copy_all_display_modes(display: UInt32, options: Int) -> Optional[CfRef[CFArray]]:
    return CfRef[CFArray].from_create_rule(CGDisplayCopyAllDisplayModes(display, options))


def associate_mouse_and_cursor(connected: Bool) -> CGError:
    return CGAssociateMouseAndMouseCursorPosition((Int32(1) if connected else Int32(0)))


def display_fade(token: CGDisplayFadeReservationToken, duration: CGDisplayFadeInterval, start_blend: CGDisplayBlendFraction, end_blend: CGDisplayBlendFraction, red_blend: Float32, green_blend: Float32, blue_blend: Float32, synchronous: Bool) -> CGError:
    return CGDisplayFade(token, duration, start_blend, end_blend, red_blend, green_blend, blue_blend, (Int32(1) if synchronous else Int32(0)))

