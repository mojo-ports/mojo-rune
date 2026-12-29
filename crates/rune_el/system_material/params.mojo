# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/system_material/params.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-element system material appearance overrides (`MaterialParams`), macOS
`NSVisualEffectMaterial` presets (`MacVisualEffectMaterial`), and the 16-bit fade-mask key.

Rust field names are kept as `v_<field>` here because Mojo does not allow a field and a builder
method to share a name; the builder methods keep the Rust names, and `get_<field>()` reads them.
"""
from std.math import isfinite

from rune_core.color import Color
from rune_el.system_material.mod import SystemMaterial

comptime MAX_MATERIAL_SATURATION: Float32 = 4.0
comptime MAX_MATERIAL_BLUR: Float32 = 128.0
comptime MAX_MATERIAL_BRIGHTNESS: Float32 = 4.0
comptime DEFAULT_BACKDROP_BLUR: Float32 = 24.0
comptime BACKDROP_LUMA_R: Float32 = 0.2126
comptime BACKDROP_LUMA_G: Float32 = 0.7152
comptime BACKDROP_LUMA_B: Float32 = 0.0722
comptime FADE_MASK_1D_LEN = 1024
comptime FADE_MASK_2D_LEN = 128
comptime MAX_MASK_CACHE_ENTRIES = 8
comptime MAX_MASK_CACHE_BYTES = 256 * 1024


def _clamp_param(v: Float32, max: Float32) -> Optional[Float32]:
    if not isfinite(v):
        return Optional[Float32]()
    if v <= 0.0:
        return Optional[Float32](Float32(0.0))
    if v > max:
        return Optional[Float32](max)
    return Optional[Float32](v)


def _clamp_signed(v: Float32, lo: Float32, hi: Float32) -> Optional[Float32]:
    if not isfinite(v):
        return Optional[Float32]()
    if v < lo:
        return Optional[Float32](lo)
    if v > hi:
        return Optional[Float32](hi)
    if v == 0.0:
        return Optional[Float32](Float32(0.0))
    return Optional[Float32](v)


@fieldwise_init
struct FadeRamp(Copyable, ImplicitlyCopyable, Equatable):
    """A linear opacity ramp `(start, end)` in `0.0..=1.0`."""

    var a: Float32
    var b: Float32

    def __eq__(self, o: Self) -> Bool:
        return self.a == o.a and self.b == o.b

    def __ne__(self, o: Self) -> Bool:
        return not (self == o)


def _sanitize_fade(start: Float32, end: Float32) -> Optional[FadeRamp]:
    var a_opt = _clamp_param(start, 1.0)
    var b_opt = _clamp_param(end, 1.0)
    if not Bool(a_opt) or not Bool(b_opt):
        return Optional[FadeRamp]()
    var a = a_opt.value()
    var b = b_opt.value()
    if a == 1.0 and b == 1.0:
        return Optional[FadeRamp]()
    return Optional[FadeRamp](FadeRamp(a, b))


@fieldwise_init
struct MacVisualEffectMaterial(Copyable, ImplicitlyCopyable, Equatable):
    """Modern semantic AppKit `NSVisualEffectMaterial` preset, stored as its raw AppKit code."""

    var raw: Int

    def __eq__(self, o: Self) -> Bool:
        return self.raw == o.raw

    def __ne__(self, o: Self) -> Bool:
        return self.raw != o.raw

    def to_raw(self) -> Int:
        """Raw AppKit `NSVisualEffectMaterial` (`NSInteger`) enum code."""
        return self.raw

    @staticmethod
    def titlebar() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(3)

    @staticmethod
    def selection() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(4)

    @staticmethod
    def menu() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(5)

    @staticmethod
    def popover() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(6)

    @staticmethod
    def sidebar() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(7)

    @staticmethod
    def header_view() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(10)

    @staticmethod
    def sheet() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(11)

    @staticmethod
    def window_background() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(12)

    @staticmethod
    def hud_window() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(13)

    @staticmethod
    def full_screen_ui() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(15)

    @staticmethod
    def tool_tip() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(17)

    @staticmethod
    def content_background() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(18)

    @staticmethod
    def under_window_background() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(21)

    @staticmethod
    def under_page_background() -> MacVisualEffectMaterial:
        return MacVisualEffectMaterial(22)


struct MaterialParams(Copyable, ImplicitlyCopyable, Movable):
    """Optional per-element appearance overrides; every field defaults to `None`."""

    var v_tint: Optional[Color]
    var v_tint_opacity: Optional[Float32]
    var v_luminosity_opacity: Optional[Float32]
    var v_saturation: Optional[Float32]
    var v_macos_material: Optional[MacVisualEffectMaterial]
    var v_fade_x: Optional[FadeRamp]
    var v_fade_y: Optional[FadeRamp]
    var v_blur: Optional[Float32]
    var v_brightness: Optional[Float32]
    var v_lift: Optional[Float32]
    var v_highlights: Optional[Float32]
    var v_shadows: Optional[Float32]

    def __init__(out self):
        """Empty overrides: keep every platform preset's default."""
        self.v_tint = Optional[Color]()
        self.v_tint_opacity = Optional[Float32]()
        self.v_luminosity_opacity = Optional[Float32]()
        self.v_saturation = Optional[Float32]()
        self.v_macos_material = Optional[MacVisualEffectMaterial]()
        self.v_fade_x = Optional[FadeRamp]()
        self.v_fade_y = Optional[FadeRamp]()
        self.v_blur = Optional[Float32]()
        self.v_brightness = Optional[Float32]()
        self.v_lift = Optional[Float32]()
        self.v_highlights = Optional[Float32]()
        self.v_shadows = Optional[Float32]()

    def tint(var self, color: Color) -> Self:
        self.v_tint = Optional[Color](color)
        return self^

    def tint_opacity(var self, opacity: Float32) -> Self:
        self.v_tint_opacity = _clamp_param(opacity, 1.0)
        return self^

    def luminosity_opacity(var self, opacity: Float32) -> Self:
        self.v_luminosity_opacity = _clamp_param(opacity, 1.0)
        return self^

    def saturation(var self, saturation: Float32) -> Self:
        self.v_saturation = _clamp_param(saturation, MAX_MATERIAL_SATURATION)
        return self^

    def macos_material(var self, material: MacVisualEffectMaterial) -> Self:
        self.v_macos_material = Optional[MacVisualEffectMaterial](material)
        return self^

    def fade_x(var self, left: Float32, right: Float32) -> Self:
        self.v_fade_x = _sanitize_fade(left, right)
        return self^

    def fade_y(var self, top: Float32, bottom: Float32) -> Self:
        self.v_fade_y = _sanitize_fade(top, bottom)
        return self^

    def blur(var self, pts: Float32) -> Self:
        self.v_blur = _clamp_param(pts, MAX_MATERIAL_BLUR)
        return self^

    def brightness(var self, gain: Float32) -> Self:
        self.v_brightness = _clamp_param(gain, MAX_MATERIAL_BRIGHTNESS)
        return self^

    def lift(var self, offset: Float32) -> Self:
        self.v_lift = _clamp_signed(offset, -1.0, 1.0)
        return self^

    def highlights(var self, ceiling: Float32) -> Self:
        self.v_highlights = _clamp_param(ceiling, 1.0)
        return self^

    def shadows(var self, floor: Float32) -> Self:
        self.v_shadows = _clamp_param(floor, 1.0)
        return self^

    def get_tint(self) -> Optional[Color]:
        return self.v_tint

    def get_tint_opacity(self) -> Optional[Float32]:
        return self.v_tint_opacity

    def get_luminosity_opacity(self) -> Optional[Float32]:
        return self.v_luminosity_opacity

    def get_saturation(self) -> Optional[Float32]:
        return self.v_saturation

    def get_macos_material(self) -> Optional[MacVisualEffectMaterial]:
        return self.v_macos_material

    def get_fade_x(self) -> Optional[FadeRamp]:
        return self.v_fade_x

    def get_fade_y(self) -> Optional[FadeRamp]:
        return self.v_fade_y

    def get_blur(self) -> Optional[Float32]:
        return self.v_blur

    def get_brightness(self) -> Optional[Float32]:
        return self.v_brightness

    def get_lift(self) -> Optional[Float32]:
        return self.v_lift

    def get_highlights(self) -> Optional[Float32]:
        return self.v_highlights

    def get_shadows(self) -> Optional[Float32]:
        return self.v_shadows

    def fade_mask_key(self) -> Optional[FadeMaskKey]:
        return FadeMaskKey.from_params(self)


def visual_effect_config(
    material: SystemMaterial, params: MaterialParams
) -> Tuple[Int, Int, Int]:
    """AppKit `(material, blendingMode, state)` for non-Glass materials."""
    var default_code: Int
    var state: Int
    if material == SystemMaterial.sidebar():
        default_code = MacVisualEffectMaterial.sidebar().to_raw()
        state = 0
    else:
        default_code = MacVisualEffectMaterial.popover().to_raw()
        state = 1
    var override = params.get_macos_material()
    var ve_material = default_code
    if Bool(override):
        ve_material = override.value().to_raw()
    return (ve_material, 0, state)


def _quantize_fade(v: Float32) -> UInt16:
    var clamped: Float32 = v
    if v <= 0.0:
        clamped = 0.0
    elif v >= 1.0:
        clamped = 1.0
    return UInt16(Int(clamped * 65535.0 + 0.5))


@fieldwise_init
struct FadeMaskKey(Copyable, ImplicitlyCopyable, Equatable):
    """16-bit quantized fade ramp endpoints identifying a unique mask image."""

    var left: UInt16
    var right: UInt16
    var top: UInt16
    var bottom: UInt16

    def __eq__(self, o: Self) -> Bool:
        return (
            self.left == o.left
            and self.right == o.right
            and self.top == o.top
            and self.bottom == o.bottom
        )

    def __ne__(self, o: Self) -> Bool:
        return not (self == o)

    @staticmethod
    def from_params(params: MaterialParams) -> Optional[FadeMaskKey]:
        var unset = UInt16(65535)
        var left = unset
        var right = unset
        var top = unset
        var bottom = unset
        var fx = params.get_fade_x()
        if Bool(fx):
            left = _quantize_fade(fx.value().a)
            right = _quantize_fade(fx.value().b)
        var fy = params.get_fade_y()
        if Bool(fy):
            top = _quantize_fade(fy.value().a)
            bottom = _quantize_fade(fy.value().b)
        if left == unset and right == unset and top == unset and bottom == unset:
            return Optional[FadeMaskKey]()
        return Optional[FadeMaskKey](FadeMaskKey(left, right, top, bottom))
