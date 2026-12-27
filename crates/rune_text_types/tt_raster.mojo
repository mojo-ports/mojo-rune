# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Raster mode, subpixel order, Apple pipeline, and glyph effect descriptors."""
from std.math import isfinite

comptime WINDFOIL_KEY: UInt8 = 0x40
comptime STROKE_KEY: UInt8 = 0x20
comptime SHADOW_KEY: UInt8 = 0x21


@fieldwise_init
struct ApplePipeline(Copyable, ImplicitlyCopyable, Equatable):
    var dilate: Bool
    var flatten: Bool
    var hint: Bool

    comptime SMOOTHED = ApplePipeline(True, True, True)
    comptime UNSMOOTHED = ApplePipeline(False, True, True)

    def bits(self) -> UInt8:
        return UInt8(self.dilate) | (UInt8(self.flatten) << 1) | (UInt8(self.hint) << 2)


enum Coverage(Copyable, ImplicitlyCopyable, Equatable):
    case Box
    case Slug
    case Rgb
    case Bgr

    def to_tag(self) -> UInt8:
        match self:
            case Coverage.Box:
                return 0
            case Coverage.Slug:
                return 1
            case Coverage.Rgb:
                return 2
            case Coverage.Bgr:
                return 4


enum OutlineHint(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case CoreGraphics
    case Auto
    case DirectWrite


@fieldwise_init
struct Look(Copyable, ImplicitlyCopyable, Equatable):
    var macos_weight: Bool
    var coverage: Coverage
    var hint: OutlineHint
    var whole_pens: Bool


enum SmoothingSupportKind(Copyable, ImplicitlyCopyable, Equatable):
    case Yes
    case Fallback
    case No


@fieldwise_init
struct SmoothingSupport(Copyable, ImplicitlyCopyable, Equatable):
    var kind: SmoothingSupportKind
    var reason: StaticString


enum FontSmoothing(Copyable, ImplicitlyCopyable, Equatable):
    case On
    case Off
    case DirectWrite
    case Windfoil
    case WindfoilChromium
    case Slug
    case HintedGpu
    case Hinted
    case WindfoilRgb
    case ClearType

    @staticmethod
    def all() -> List[FontSmoothing]:
        return [
            FontSmoothing.Windfoil, FontSmoothing.WindfoilChromium,
            FontSmoothing.Slug, FontSmoothing.WindfoilRgb,
            FontSmoothing.HintedGpu, FontSmoothing.Hinted,
            FontSmoothing.DirectWrite, FontSmoothing.ClearType,
            FontSmoothing.On, FontSmoothing.Off,
        ]

    @staticmethod
    def default() -> FontSmoothing:
        return FontSmoothing.Off

    @staticmethod
    def classic() -> FontSmoothing:
        return FontSmoothing.Off

    def pipeline(self) -> ApplePipeline:
        if self == Self.On:
            return ApplePipeline.SMOOTHED
        return ApplePipeline.UNSMOOTHED

    def pipeline_with_user_smoothing(self, user_smoothing_allowed: Bool) -> ApplePipeline:
        if self == Self.Windfoil or (self == Self.On and user_smoothing_allowed):
            return ApplePipeline.SMOOTHED
        return ApplePipeline.UNSMOOTHED

    def look(self) -> Optional[Look]:
        if self == Self.Windfoil:
            return Look(True, Coverage.Box, OutlineHint.CoreGraphics, False)
        if self == Self.WindfoilChromium:
            return Look(False, Coverage.Box, OutlineHint.DirectWrite, False)
        if self == Self.Slug:
            return Look(False, Coverage.Slug, OutlineHint.None_, False)
        if self == Self.HintedGpu:
            return Look(False, Coverage.Box, OutlineHint.Auto, False)
        if self == Self.Hinted:
            return Look(False, Coverage.Box, OutlineHint.Auto, True)
        if self == Self.WindfoilRgb:
            return Look(False, Coverage.Rgb, OutlineHint.DirectWrite, False)
        return None

    def outline_key(self) -> Optional[UInt8]:
        match self:
            case FontSmoothing.Windfoil:
                return WINDFOIL_KEY
            case FontSmoothing.WindfoilChromium:
                return WINDFOIL_KEY | 1
            case FontSmoothing.Slug:
                return WINDFOIL_KEY | 2
            case FontSmoothing.HintedGpu:
                return WINDFOIL_KEY | 3
            case FontSmoothing.Hinted:
                return WINDFOIL_KEY | 4
            case FontSmoothing.WindfoilRgb:
                return WINDFOIL_KEY | 5
            case _:
                return None

    def lcd(self) -> Bool:
        return self == Self.WindfoilRgb or self == Self.ClearType

    def drawn(self, lcd_ok: Bool) -> FontSmoothing:
        if not lcd_ok:
            if self == Self.WindfoilRgb:
                return Self.WindfoilChromium
            if self == Self.ClearType:
                return Self.DirectWrite
        return self

    def support(self) -> SmoothingSupport:
        if self == Self.On or self == Self.Off:
            return SmoothingSupport(SmoothingSupportKind.Yes, "")
        return SmoothingSupport(SmoothingSupportKind.No, "requires text-full")


def browser_default(platform: StringSpan, touch_points: UInt32) -> FontSmoothing:
    var bytes = platform.as_bytes()
    if len(bytes) >= 3 and touch_points <= 1:
        if (bytes[0] | 0x20) == 0x6D and (bytes[1] | 0x20) == 0x61 and (bytes[2] | 0x20) == 0x63:
            return FontSmoothing.On
    return FontSmoothing.Off


enum GlyphEffectKind(Copyable, ImplicitlyCopyable, Equatable):
    case Stroke
    case Shadow


@fieldwise_init
struct GlyphEffect(Copyable, ImplicitlyCopyable, Equatable):
    var _kind: GlyphEffectKind
    var _stroke_px: Float32
    var _blur_px: Float32

    @staticmethod
    def stroke(width_px: Float32) -> GlyphEffect:
        return GlyphEffect(GlyphEffectKind.Stroke, width_px, 0.0)

    @staticmethod
    def shadow(stroke_px: Float32, blur_px: Float32) -> GlyphEffect:
        return GlyphEffect(GlyphEffectKind.Shadow, stroke_px, blur_px)

    def key_bits(self) -> Tuple[UInt8, UInt32]:
        var stroke = UInt32(_quantize_px(self._stroke_px)) << 16
        if self._kind == GlyphEffectKind.Stroke:
            return (STROKE_KEY, stroke)
        return (SHADOW_KEY, stroke | UInt32(_quantize_px(self._blur_px)))


def _quantize_px(px: Float32) -> UInt16:
    if not isfinite(px) or px <= 0.0:
        return 0
    var scaled = px * 16.0
    if scaled >= 65535.0:
        return 65535
    var whole = UInt16(scaled)
    # Rust's f32::round rounds positive halfway cases upward.
    return max(whole + UInt16(scaled - Float32(whole) >= 0.5), 1)


enum SubpixelOrder(Copyable, ImplicitlyCopyable, Equatable):
    case Rgb
    case Bgr
    case Flat

    @staticmethod
    def default() -> SubpixelOrder:
        return SubpixelOrder.Rgb

    def is_bgr(self) -> Bool:
        return self == Self.Bgr

    def allows_lcd(self) -> Bool:
        return self != Self.Flat

    def to_tag(self) -> UInt8:
        match self:
            case SubpixelOrder.Rgb:
                return 1
            case SubpixelOrder.Bgr:
                return 2
            case SubpixelOrder.Flat:
                return 3

    @staticmethod
    def from_tag(tag: UInt8) -> Optional[SubpixelOrder]:
        if tag == 1:
            return SubpixelOrder.Rgb
        if tag == 2:
            return SubpixelOrder.Bgr
        if tag == 3:
            return SubpixelOrder.Flat
        return None
