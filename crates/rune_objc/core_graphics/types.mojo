# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/core_graphics/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `core_graphics/types.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""




comptime BooleanT = Int32
comptime CGFontIndex = UInt16
comptime CGGlyph = CGFontIndex
comptime CGDirectDisplayID = UInt32
comptime CGDisplayFadeReservationToken = UInt32
comptime CGDisplayBlendFraction = Float32
comptime CGDisplayFadeInterval = Float32
comptime CGDisplayReservationInterval = Float32
comptime CGWindowLevel = Int32
comptime kCGDisplayFadeReservationInvalidToken = CGDisplayFadeReservationToken(0)
comptime kCGDisplayBlendNormal = CGDisplayBlendFraction(0.0)
comptime kCGDisplayBlendSolidColor = CGDisplayBlendFraction(1.0)
comptime kCGMaxDisplayReservationInterval = CGDisplayReservationInterval(15.0)
comptime kCGNumReservedWindowLevels = Int32(16)
comptime kCGNumReservedBaseWindowLevels = Int32(5)
comptime kCGBaseWindowLevel = CGWindowLevel(Int32.min)
comptime kCGMinimumWindowLevel = CGWindowLevel(kCGBaseWindowLevel + kCGNumReservedBaseWindowLevels)
comptime kCGMaximumWindowLevel = CGWindowLevel(Int32.max - kCGNumReservedWindowLevels)
comptime kCGDesktopWindowLevel = CGWindowLevel(kCGMinimumWindowLevel + 20)
comptime kCGDesktopIconWindowLevel = CGWindowLevel(kCGDesktopWindowLevel + 20)
comptime kCGBackstopMenuLevel = CGWindowLevel(-20)
comptime kCGNormalWindowLevel = CGWindowLevel(0)
comptime kCGFloatingWindowLevel = CGWindowLevel(3)
comptime kCGTornOffMenuWindowLevel = CGWindowLevel(3)
comptime kCGModalPanelWindowLevel = CGWindowLevel(8)
comptime kCGUtilityWindowLevel = CGWindowLevel(19)
comptime kCGDockWindowLevel = CGWindowLevel(20)
comptime kCGMainMenuWindowLevel = CGWindowLevel(24)
comptime kCGStatusWindowLevel = CGWindowLevel(25)
comptime kCGPopUpMenuWindowLevel = CGWindowLevel(101)
comptime kCGOverlayWindowLevel = CGWindowLevel(102)
comptime kCGHelpWindowLevel = CGWindowLevel(200)
comptime kCGDraggingWindowLevel = CGWindowLevel(500)
comptime kCGScreenSaverWindowLevel = CGWindowLevel(1000)
comptime kCGAssistiveTechHighWindowLevel = CGWindowLevel(1500)
comptime kCGCursorWindowLevel = CGWindowLevel(kCGMaximumWindowLevel - 1)

@fieldwise_init
struct CGError(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGError(Int32)`."""

    var value: Int32

    comptime Success = CGError(Int32(0))
    comptime Failure = CGError(Int32(1000))
    comptime IllegalArgument = CGError(Int32(1001))
    comptime InvalidConnection = CGError(Int32(1002))
    comptime InvalidContext = CGError(Int32(1003))
    comptime CannotComplete = CGError(Int32(1004))
    comptime NotImplemented = CGError(Int32(1006))
    comptime RangeCheck = CGError(Int32(1007))
    comptime TypeCheck = CGError(Int32(1008))
    comptime InvalidOperation = CGError(Int32(1010))
    comptime NoneAvailable = CGError(Int32(1011))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGError(", self.value, ")")

@fieldwise_init
struct CGWindowLevelKey(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGWindowLevelKey(Int32)`."""

    var value: Int32

    comptime BaseWindowLevelKey = CGWindowLevelKey(Int32(0))
    comptime MinimumWindowLevelKey = CGWindowLevelKey(Int32(1))
    comptime DesktopWindowLevelKey = CGWindowLevelKey(Int32(2))
    comptime BackstopMenuLevelKey = CGWindowLevelKey(Int32(3))
    comptime NormalWindowLevelKey = CGWindowLevelKey(Int32(4))
    comptime FloatingWindowLevelKey = CGWindowLevelKey(Int32(5))
    comptime TornOffMenuWindowLevelKey = CGWindowLevelKey(Int32(6))
    comptime DockWindowLevelKey = CGWindowLevelKey(Int32(7))
    comptime MainMenuWindowLevelKey = CGWindowLevelKey(Int32(8))
    comptime StatusWindowLevelKey = CGWindowLevelKey(Int32(9))
    comptime ModalPanelWindowLevelKey = CGWindowLevelKey(Int32(10))
    comptime PopUpMenuWindowLevelKey = CGWindowLevelKey(Int32(11))
    comptime DraggingWindowLevelKey = CGWindowLevelKey(Int32(12))
    comptime ScreenSaverWindowLevelKey = CGWindowLevelKey(Int32(13))
    comptime MaximumWindowLevelKey = CGWindowLevelKey(Int32(14))
    comptime OverlayWindowLevelKey = CGWindowLevelKey(Int32(15))
    comptime HelpWindowLevelKey = CGWindowLevelKey(Int32(16))
    comptime UtilityWindowLevelKey = CGWindowLevelKey(Int32(17))
    comptime DesktopIconWindowLevelKey = CGWindowLevelKey(Int32(18))
    comptime CursorWindowLevelKey = CGWindowLevelKey(Int32(19))
    comptime AssistiveTechHighWindowLevelKey = CGWindowLevelKey(Int32(20))
    comptime NumberOfWindowLevelKeys = CGWindowLevelKey(Int32(21))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGWindowLevelKey(", self.value, ")")

@fieldwise_init
struct CGImageAlphaInfo(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGImageAlphaInfo(UInt32)`."""

    var value: UInt32

    comptime None_ = CGImageAlphaInfo(UInt32(0))
    comptime PremultipliedLast = CGImageAlphaInfo(UInt32(1))
    comptime PremultipliedFirst = CGImageAlphaInfo(UInt32(2))
    comptime Last = CGImageAlphaInfo(UInt32(3))
    comptime First = CGImageAlphaInfo(UInt32(4))
    comptime NoneSkipLast = CGImageAlphaInfo(UInt32(5))
    comptime NoneSkipFirst = CGImageAlphaInfo(UInt32(6))
    comptime Only = CGImageAlphaInfo(UInt32(7))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGImageAlphaInfo(", self.value, ")")

@fieldwise_init
struct CGImageComponentInfo(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGImageComponentInfo(UInt32)`."""

    var value: UInt32

    comptime Integer = CGImageComponentInfo(UInt32(0))
    comptime Float = CGImageComponentInfo(UInt32(1 << 8))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGImageComponentInfo(", self.value, ")")

@fieldwise_init
struct CGImageByteOrderInfo(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGImageByteOrderInfo(UInt32)`."""

    var value: UInt32

    comptime OrderMask = CGImageByteOrderInfo(UInt32(0x7000))
    comptime OrderDefault = CGImageByteOrderInfo(UInt32(0))
    comptime Order16Little = CGImageByteOrderInfo(UInt32(0x1000))
    comptime Order32Little = CGImageByteOrderInfo(UInt32(0x2000))
    comptime Order16Big = CGImageByteOrderInfo(UInt32(0x3000))
    comptime Order32Big = CGImageByteOrderInfo(UInt32(0x4000))
    comptime Order16Host = CGImageByteOrderInfo(UInt32(0x1000))
    comptime Order32Host = CGImageByteOrderInfo(UInt32(0x2000))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGImageByteOrderInfo(", self.value, ")")

@fieldwise_init
struct CGImagePixelFormatInfo(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGImagePixelFormatInfo(UInt32)`."""

    var value: UInt32

    comptime Packed = CGImagePixelFormatInfo(UInt32(0))
    comptime RGB555 = CGImagePixelFormatInfo(UInt32(0x10000))
    comptime RGB565 = CGImagePixelFormatInfo(UInt32(0x20000))
    comptime RGB101010 = CGImagePixelFormatInfo(UInt32(0x30000))
    comptime RGBCIF10 = CGImagePixelFormatInfo(UInt32(0x40000))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGImagePixelFormatInfo(", self.value, ")")

@fieldwise_init
struct CGBitmapInfo(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_bitflags!` `CGBitmapInfo(UInt32)`."""

    var value: UInt32

    comptime AlphaInfoMask = CGBitmapInfo(UInt32(0x1F))
    comptime ComponentInfoMask = CGBitmapInfo(UInt32(0x0F00))
    comptime FloatInfoMask = CGBitmapInfo(UInt32(0x0F00))
    comptime ByteOrderInfoMask = CGBitmapInfo(UInt32(0x7000))
    comptime ByteOrderMask = CGBitmapInfo(UInt32(0x7000))
    comptime PixelFormatInfoMask = CGBitmapInfo(UInt32(0xF0000))
    comptime FloatComponents = CGBitmapInfo(UInt32(1 << 8))
    comptime ByteOrderDefault = CGBitmapInfo(UInt32(0))
    comptime ByteOrder16Little = CGBitmapInfo(UInt32(0x1000))
    comptime ByteOrder32Little = CGBitmapInfo(UInt32(0x2000))
    comptime ByteOrder16Big = CGBitmapInfo(UInt32(0x3000))
    comptime ByteOrder32Big = CGBitmapInfo(UInt32(0x4000))
    comptime ByteOrder16Host = CGBitmapInfo(UInt32(0x1000))
    comptime ByteOrder32Host = CGBitmapInfo(UInt32(0x2000))

    @staticmethod
    def empty() -> CGBitmapInfo:
        return CGBitmapInfo(0)

    def bits(self) -> UInt32:
        return self.value

    def is_empty(self) -> Bool:
        return self.value == 0

    def contains(self, other: CGBitmapInfo) -> Bool:
        return (self.value & other.value) == other.value

    def intersects(self, other: CGBitmapInfo) -> Bool:
        return (self.value & other.value) != 0

    def __or__(self, other: CGBitmapInfo) -> CGBitmapInfo:
        return CGBitmapInfo(self.value | other.value)

    def __and__(self, other: CGBitmapInfo) -> CGBitmapInfo:
        return CGBitmapInfo(self.value & other.value)

    def __xor__(self, other: CGBitmapInfo) -> CGBitmapInfo:
        return CGBitmapInfo(self.value ^ other.value)

    def __invert__(self) -> CGBitmapInfo:
        return CGBitmapInfo(~self.value)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGBitmapInfo(", self.value, ")")

@fieldwise_init
struct CGColorRenderingIntent(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGColorRenderingIntent(Int32)`."""

    var value: Int32

    comptime RenderingIntentDefault = CGColorRenderingIntent(Int32(0))
    comptime RenderingIntentAbsoluteColorimetric = CGColorRenderingIntent(Int32(1))
    comptime RenderingIntentRelativeColorimetric = CGColorRenderingIntent(Int32(2))
    comptime RenderingIntentPerceptual = CGColorRenderingIntent(Int32(3))
    comptime RenderingIntentSaturation = CGColorRenderingIntent(Int32(4))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGColorRenderingIntent(", self.value, ")")

@fieldwise_init
struct CGColorSpaceModel(Copyable, Equatable, ImplicitlyCopyable, RegisterPassable, Writable):
    """Upstream `define_enum!` `CGColorSpaceModel(Int32)`."""

    var value: Int32

    comptime Unknown = CGColorSpaceModel(Int32(-1))
    comptime Monochrome = CGColorSpaceModel(Int32(0))
    comptime RGB = CGColorSpaceModel(Int32(1))
    comptime CMYK = CGColorSpaceModel(Int32(2))
    comptime Lab = CGColorSpaceModel(Int32(3))
    comptime DeviceN = CGColorSpaceModel(Int32(4))
    comptime Indexed = CGColorSpaceModel(Int32(5))
    comptime Pattern = CGColorSpaceModel(Int32(6))
    comptime XYZ = CGColorSpaceModel(Int32(7))

    def write_to(self, mut writer: Some[Writer]):
        writer.write("CGColorSpaceModel(", self.value, ")")

