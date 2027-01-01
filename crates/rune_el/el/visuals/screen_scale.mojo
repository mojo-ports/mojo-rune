# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/visuals/screen_scale.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Screen-unit scale modes (`ScaleMode`, `ScreenScale`) and the inherited per-element tri-state
# override (`ScreenUnitOverride`).
#
# Not ported here: the `El` builder methods (`scale_mode`, `live_scale_screen`, `non_scaling_strokes`,
# `screen_text`, `screen_box`). They are `El` methods owned by the el builder parts, and they need
# `El.vis.cold` and `rare_extra_get_mut_if`, which are not in Mojo yet.
"""Screen-unit scale modes and the per-element `ScreenUnitOverride` tri-state."""


enum ScaleMode(Copyable, ImplicitlyCopyable, Equatable):
    """How a scaled subtree draws its geometry under `scale` or `live_scale` (default `Layer`)."""
    case Layer
    case ScreenUnits


struct ScreenScale(Copyable, ImplicitlyCopyable, Equatable):
    """Which primitives stay in screen units instead of multiplying by the effective scale."""

    var non_scaling_strokes: Bool
    var screen_text: Bool

    def __init__(out self, non_scaling_strokes: Bool, screen_text: Bool):
        self.non_scaling_strokes = non_scaling_strokes
        self.screen_text = screen_text

    @staticmethod
    def none() -> Self:
        """Scale everything with the element (matches `ScaleMode.Layer`)."""
        return Self(False, False)

    @staticmethod
    def strokes() -> Self:
        """Keep strokes, borders, dashed-border patterns, and outlines in screen units."""
        return Self(True, False)

    @staticmethod
    def text() -> Self:
        """Keep text elements at 1x around their scaled origin; strokes and borders scale."""
        return Self(False, True)

    @staticmethod
    def all() -> Self:
        """Keep both strokes/borders and text in screen units (matches `ScaleMode.ScreenUnits`)."""
        return Self(True, True)

    def any(self) -> Bool:
        """True when either `non_scaling_strokes` or `screen_text` is enabled."""
        return self.non_scaling_strokes or self.screen_text

    def __eq__(self, other: Self) -> Bool:
        return self.non_scaling_strokes == other.non_scaling_strokes and self.screen_text == other.screen_text

    def __ne__(self, other: Self) -> Bool:
        return not (self == other)


def scale_mode_flags(mode: ScaleMode) -> ScreenScale:
    """The `ScreenScale` that `El.scale_mode(mode)` sets (`Layer` -> none, `ScreenUnits` -> all)."""
    if mode == ScaleMode.Layer:
        return ScreenScale.none()
    return ScreenScale.all()


struct ScreenUnitOverride(Copyable, ImplicitlyCopyable, Equatable):
    """Compact 1-byte per-element tri-state override for inherited `ScreenScale` flags.

    Each flag uses 2 bits: 0 = inherit, 1 = false, 2 = true. The strokes flag is bits 0-1 and the
    text flag is bits 2-3.
    """

    var bits: UInt8

    comptime MASK: UInt8 = 0b11
    comptime OFF: UInt8 = 1
    comptime ON: UInt8 = 2
    comptime STROKES_SHIFT: UInt8 = 0
    comptime TEXT_SHIFT: UInt8 = 2

    def __init__(out self):
        self.bits = 0

    @staticmethod
    def inherit() -> Self:
        return Self()

    def is_inherit(self) -> Bool:
        return self.bits == 0

    def __eq__(self, other: Self) -> Bool:
        return self.bits == other.bits

    def __ne__(self, other: Self) -> Bool:
        return self.bits != other.bits

    def _set_slot(mut self, shift: UInt8, on: Bool):
        var slot: UInt8 = Self.ON if on else Self.OFF
        self.bits = (self.bits & ~(Self.MASK << shift)) | (slot << shift)

    def set_strokes(mut self, on: Bool):
        self._set_slot(Self.STROKES_SHIFT, on)

    def set_text(mut self, on: Bool):
        self._set_slot(Self.TEXT_SHIFT, on)

    def resolve(self, inherited: ScreenScale) -> ScreenScale:
        """The effective flags: `inherited` where a slot is 0, otherwise the slot's own value."""
        if self.bits == 0:
            return inherited
        var strokes_slot = (self.bits >> Self.STROKES_SHIFT) & Self.MASK
        var text_slot = (self.bits >> Self.TEXT_SHIFT) & Self.MASK
        var strokes = inherited.non_scaling_strokes
        if strokes_slot == Self.OFF:
            strokes = False
        elif strokes_slot == Self.ON:
            strokes = True
        var text = inherited.screen_text
        if text_slot == Self.OFF:
            text = False
        elif text_slot == Self.ON:
            text = True
        return ScreenScale(strokes, text)
