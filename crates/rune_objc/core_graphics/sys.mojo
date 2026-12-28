# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_graphics/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_graphics/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.core_graphics.types import (CGBitmapInfo, CGColorRenderingIntent, CGColorSpaceModel, CGDisplayBlendFraction, CGDisplayFadeInterval, CGDisplayFadeReservationToken, CGDisplayReservationInterval, CGError, CGImageAlphaInfo, CGWindowLevelKey)
from rune_objc.runtime.mod import (CGPoint, CGRect, RefType, cfn, global_ptr)


comptime CGColorSpaceRef = Int  # *const CGColorSpace
comptime CGColorRef = Int  # *const CGColor
comptime CGDataProviderRef = Int  # *const CGDataProvider
comptime CGImageRef = Int  # *const CGImage
comptime CGContextRef = Int  # *const CGContext
comptime CGFontRef = Int  # *const CGFont
comptime CGPathRef = Int  # *const CGPath
comptime CGDisplayModeRef = Int  # *const CGDisplayMode


def kCGColorSpaceGenericGray() -> Int:
    return global_ptr("kCGColorSpaceGenericGray")


def kCGColorSpaceGenericRGBLinear() -> Int:
    return global_ptr("kCGColorSpaceGenericRGBLinear")


def kCGColorSpaceSRGB() -> Int:
    return global_ptr("kCGColorSpaceSRGB")


def kCGColorSpaceLinearSRGB() -> Int:
    return global_ptr("kCGColorSpaceLinearSRGB")


def kCGColorSpaceExtendedSRGB() -> Int:
    return global_ptr("kCGColorSpaceExtendedSRGB")


def kCGColorSpaceExtendedLinearSRGB() -> Int:
    return global_ptr("kCGColorSpaceExtendedLinearSRGB")


def kCGColorSpaceDisplayP3() -> Int:
    return global_ptr("kCGColorSpaceDisplayP3")


def kCGColorSpaceExtendedDisplayP3() -> Int:
    return global_ptr("kCGColorSpaceExtendedDisplayP3")


def kCGColorSpaceITUR_709() -> Int:
    return global_ptr("kCGColorSpaceITUR_709")


def kCGColorSpaceITUR_2020() -> Int:
    return global_ptr("kCGColorSpaceITUR_2020")


def kCGColorSpaceITUR_2100_PQ() -> Int:
    return global_ptr("kCGColorSpaceITUR_2100_PQ")


def kCGColorSpaceITUR_2100_HLG() -> Int:
    return global_ptr("kCGColorSpaceITUR_2100_HLG")


def CGColorSpaceGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGColorSpaceGetTypeID")()


def CGColorSpaceCreateDeviceGray() -> Int:
    return cfn[def() thin abi("C") -> Int]("CGColorSpaceCreateDeviceGray")()


def CGColorSpaceCreateDeviceRGB() -> Int:
    return cfn[def() thin abi("C") -> Int]("CGColorSpaceCreateDeviceRGB")()


def CGColorSpaceCreateWithName(name: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGColorSpaceCreateWithName")(name)


def CGColorSpaceGetName(space: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGColorSpaceGetName")(space)


def CGColorSpaceCopyName(space: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGColorSpaceCopyName")(space)


def CGColorSpaceGetNumberOfComponents(space: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGColorSpaceGetNumberOfComponents")(space)


def CGColorSpaceGetModel(space: Int) -> CGColorSpaceModel:
    return cfn[def(Int) thin abi("C") -> CGColorSpaceModel]("CGColorSpaceGetModel")(space)


def CGColorSpaceIsWideGamutRGB(space: Int) -> Bool:
    return cfn[def(Int) thin abi("C") -> Bool]("CGColorSpaceIsWideGamutRGB")(space)


def CGColorGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGColorGetTypeID")()


def CGColorCreate(space: Int, components: Int) -> Int:
    return cfn[def(Int, Int) thin abi("C") -> Int]("CGColorCreate")(space, components)


def CGColorCreateGenericRGB(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Int:
    return cfn[def(Float64, Float64, Float64, Float64) thin abi("C") -> Int]("CGColorCreateGenericRGB")(red, green, blue, alpha)


def CGColorCreateSRGB(red: Float64, green: Float64, blue: Float64, alpha: Float64) -> Int:
    return cfn[def(Float64, Float64, Float64, Float64) thin abi("C") -> Int]("CGColorCreateSRGB")(red, green, blue, alpha)


def CGColorEqualToColor(color1: Int, color2: Int) -> Bool:
    return cfn[def(Int, Int) thin abi("C") -> Bool]("CGColorEqualToColor")(color1, color2)


def CGColorGetNumberOfComponents(color: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGColorGetNumberOfComponents")(color)


def CGColorGetComponents(color: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGColorGetComponents")(color)


def CGColorGetColorSpace(color: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGColorGetColorSpace")(color)


def CGDataProviderGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGDataProviderGetTypeID")()


def CGDataProviderCreateWithCFData(data: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGDataProviderCreateWithCFData")(data)


def CGImageGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGImageGetTypeID")()


def CGImageCreate(width: UInt, height: UInt, bits_per_component: UInt, bits_per_pixel: UInt, bytes_per_row: UInt, space: Int, bitmap_info: CGBitmapInfo, provider: Int, decode: Int, should_interpolate: Bool, intent: CGColorRenderingIntent) -> Int:
    return cfn[def(UInt, UInt, UInt, UInt, UInt, Int, CGBitmapInfo, Int, Int, Bool, CGColorRenderingIntent) thin abi("C") -> Int]("CGImageCreate")(width, height, bits_per_component, bits_per_pixel, bytes_per_row, space, bitmap_info, provider, decode, should_interpolate, intent)


def CGImageGetWidth(image: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGImageGetWidth")(image)


def CGImageGetHeight(image: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGImageGetHeight")(image)


def CGImageGetBitsPerComponent(image: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGImageGetBitsPerComponent")(image)


def CGImageGetBitsPerPixel(image: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGImageGetBitsPerPixel")(image)


def CGImageGetBytesPerRow(image: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGImageGetBytesPerRow")(image)


def CGImageGetColorSpace(image: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGImageGetColorSpace")(image)


def CGImageGetAlphaInfo(image: Int) -> CGImageAlphaInfo:
    return cfn[def(Int) thin abi("C") -> CGImageAlphaInfo]("CGImageGetAlphaInfo")(image)


def CGImageGetBitmapInfo(image: Int) -> CGBitmapInfo:
    return cfn[def(Int) thin abi("C") -> CGBitmapInfo]("CGImageGetBitmapInfo")(image)


def CGFontGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGFontGetTypeID")()


def CGPathGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGPathGetTypeID")()


def CGContextGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGContextGetTypeID")()


def CGBitmapContextCreate(data: Int, width: UInt, height: UInt, bits_per_component: UInt, bytes_per_row: UInt, space: Int, bitmap_info: UInt32) -> Int:
    return cfn[def(Int, UInt, UInt, UInt, UInt, Int, UInt32) thin abi("C") -> Int]("CGBitmapContextCreate")(data, width, height, bits_per_component, bytes_per_row, space, bitmap_info)


def CGBitmapContextCreateImage(context: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGBitmapContextCreateImage")(context)


def CGContextSaveGState(c: Int):
    cfn[def(Int) thin abi("C") -> None]("CGContextSaveGState")(c)


def CGContextRestoreGState(c: Int):
    cfn[def(Int) thin abi("C") -> None]("CGContextRestoreGState")(c)


def CGContextScaleCTM(c: Int, sx: Float64, sy: Float64):
    cfn[def(Int, Float64, Float64) thin abi("C") -> None]("CGContextScaleCTM")(c, sx, sy)


def CGContextTranslateCTM(c: Int, tx: Float64, ty: Float64):
    cfn[def(Int, Float64, Float64) thin abi("C") -> None]("CGContextTranslateCTM")(c, tx, ty)


def CGContextClearRect(c: Int, rect: CGRect):
    cfn[def(Int, CGRect) thin abi("C") -> None]("CGContextClearRect")(c, rect)


def CGContextSetGrayFillColor(c: Int, gray: Float64, alpha: Float64):
    cfn[def(Int, Float64, Float64) thin abi("C") -> None]("CGContextSetGrayFillColor")(c, gray, alpha)


def CGContextSetRGBFillColor(c: Int, red: Float64, green: Float64, blue: Float64, alpha: Float64):
    cfn[def(Int, Float64, Float64, Float64, Float64) thin abi("C") -> None]("CGContextSetRGBFillColor")(c, red, green, blue, alpha)


def CGContextDrawImage(c: Int, rect: CGRect, image: Int):
    cfn[def(Int, CGRect, Int) thin abi("C") -> None]("CGContextDrawImage")(c, rect, image)


def CGContextFlush(c: Int):
    cfn[def(Int) thin abi("C") -> None]("CGContextFlush")(c)


def CGContextSetShouldAntialias(c: Int, should_antialias: Bool):
    cfn[def(Int, Bool) thin abi("C") -> None]("CGContextSetShouldAntialias")(c, should_antialias)


def CGContextSetShouldSmoothFonts(c: Int, should_smooth_fonts: Bool):
    cfn[def(Int, Bool) thin abi("C") -> None]("CGContextSetShouldSmoothFonts")(c, should_smooth_fonts)


def CGContextSetAllowsFontSmoothing(c: Int, allows_font_smoothing: Bool):
    cfn[def(Int, Bool) thin abi("C") -> None]("CGContextSetAllowsFontSmoothing")(c, allows_font_smoothing)


def CGMainDisplayID() -> UInt32:
    return cfn[def() thin abi("C") -> UInt32]("CGMainDisplayID")()


def CGGetActiveDisplayList(max_displays: UInt32, active_displays: Int, display_count: Int) -> CGError:
    return cfn[def(UInt32, Int, Int) thin abi("C") -> CGError]("CGGetActiveDisplayList")(max_displays, active_displays, display_count)


def CGDisplayBounds(display: UInt32) -> CGRect:
    return cfn[def(UInt32) thin abi("C") -> CGRect]("CGDisplayBounds")(display)


def CGDisplayPixelsWide(display: UInt32) -> UInt:
    return cfn[def(UInt32) thin abi("C") -> UInt]("CGDisplayPixelsWide")(display)


def CGDisplayPixelsHigh(display: UInt32) -> UInt:
    return cfn[def(UInt32) thin abi("C") -> UInt]("CGDisplayPixelsHigh")(display)


def CGDisplayVendorNumber(display: UInt32) -> UInt32:
    return cfn[def(UInt32) thin abi("C") -> UInt32]("CGDisplayVendorNumber")(display)


def CGDisplayModelNumber(display: UInt32) -> UInt32:
    return cfn[def(UInt32) thin abi("C") -> UInt32]("CGDisplayModelNumber")(display)


def CGDisplaySerialNumber(display: UInt32) -> UInt32:
    return cfn[def(UInt32) thin abi("C") -> UInt32]("CGDisplaySerialNumber")(display)


def CGDisplayCopyDisplayMode(display: UInt32) -> Int:
    return cfn[def(UInt32) thin abi("C") -> Int]("CGDisplayCopyDisplayMode")(display)


def CGDisplayCopyAllDisplayModes(display: UInt32, options: Int) -> Int:
    return cfn[def(UInt32, Int) thin abi("C") -> Int]("CGDisplayCopyAllDisplayModes")(display, options)


def CGDisplaySetDisplayMode(display: UInt32, mode: Int, options: Int) -> CGError:
    return cfn[def(UInt32, Int, Int) thin abi("C") -> CGError]("CGDisplaySetDisplayMode")(display, mode, options)


def CGDisplayCapture(display: UInt32) -> CGError:
    return cfn[def(UInt32) thin abi("C") -> CGError]("CGDisplayCapture")(display)


def CGDisplayRelease(display: UInt32) -> CGError:
    return cfn[def(UInt32) thin abi("C") -> CGError]("CGDisplayRelease")(display)


def CGRestorePermanentDisplayConfiguration():
    cfn[def() thin abi("C") -> None]("CGRestorePermanentDisplayConfiguration")()


def CGDisplayModeGetTypeID() -> UInt:
    return cfn[def() thin abi("C") -> UInt]("CGDisplayModeGetTypeID")()


def CGDisplayModeGetWidth(mode: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGDisplayModeGetWidth")(mode)


def CGDisplayModeGetHeight(mode: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGDisplayModeGetHeight")(mode)


def CGDisplayModeGetPixelWidth(mode: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGDisplayModeGetPixelWidth")(mode)


def CGDisplayModeGetPixelHeight(mode: Int) -> UInt:
    return cfn[def(Int) thin abi("C") -> UInt]("CGDisplayModeGetPixelHeight")(mode)


def CGDisplayModeGetRefreshRate(mode: Int) -> Float64:
    return cfn[def(Int) thin abi("C") -> Float64]("CGDisplayModeGetRefreshRate")(mode)


def CGDisplayModeCopyPixelEncoding(mode: Int) -> Int:
    return cfn[def(Int) thin abi("C") -> Int]("CGDisplayModeCopyPixelEncoding")(mode)


def CGDisplayModeGetIOFlags(mode: Int) -> UInt32:
    return cfn[def(Int) thin abi("C") -> UInt32]("CGDisplayModeGetIOFlags")(mode)


def CGAcquireDisplayFadeReservation(seconds: CGDisplayReservationInterval, token: Int) -> CGError:
    return cfn[def(CGDisplayReservationInterval, Int) thin abi("C") -> CGError]("CGAcquireDisplayFadeReservation")(seconds, token)


def CGReleaseDisplayFadeReservation(token: CGDisplayFadeReservationToken) -> CGError:
    return cfn[def(CGDisplayFadeReservationToken) thin abi("C") -> CGError]("CGReleaseDisplayFadeReservation")(token)


def CGDisplayFade(token: CGDisplayFadeReservationToken, duration: CGDisplayFadeInterval, start_blend: CGDisplayBlendFraction, end_blend: CGDisplayBlendFraction, red_blend: Float32, green_blend: Float32, blue_blend: Float32, synchronous: Int32) -> CGError:
    return cfn[def(CGDisplayFadeReservationToken, CGDisplayFadeInterval, CGDisplayBlendFraction, CGDisplayBlendFraction, Float32, Float32, Float32, Int32) thin abi("C") -> CGError]("CGDisplayFade")(token, duration, start_blend, end_blend, red_blend, green_blend, blue_blend, synchronous)


def CGWarpMouseCursorPosition(new_cursor_position: CGPoint) -> CGError:
    return cfn[def(CGPoint) thin abi("C") -> CGError]("CGWarpMouseCursorPosition")(new_cursor_position)


def CGAssociateMouseAndMouseCursorPosition(connected: Int32) -> CGError:
    return cfn[def(Int32) thin abi("C") -> CGError]("CGAssociateMouseAndMouseCursorPosition")(connected)


def CGWindowLevelForKey(key: CGWindowLevelKey) -> Int32:
    return cfn[def(CGWindowLevelKey) thin abi("C") -> Int32]("CGWindowLevelForKey")(key)


def CGShieldingWindowLevel() -> Int32:
    return cfn[def() thin abi("C") -> Int32]("CGShieldingWindowLevel")()



@fieldwise_init
struct CGFont(RefType):
    """Upstream `CGFont`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr


@fieldwise_init
struct CGPath(RefType):
    """Upstream `CGPath`."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

