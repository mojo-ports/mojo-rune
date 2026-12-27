# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Isolated layer composition specification (`LayerSpec`) and rounded-clip corner curve."""
from std.math import isfinite
from rune_core.blend_mode import Blend

comptime MAX_LAYER_BLUR_SIGMA: Float32 = 64.0


def layer_blur_sigma(value: Float32) -> Float32:
    """Clamps a layer blur sigma to `0.0..=MAX_LAYER_BLUR_SIGMA`, NaN to 0 (disables filtering)."""
    if value != value:
        return 0.0
    return min(max(value, Float32(0.0)), MAX_LAYER_BLUR_SIGMA)


enum ClipCurve(Copyable, ImplicitlyCopyable, Equatable):
    case Circular
    case Continuous


@fieldwise_init
struct LayerSpec(Copyable, ImplicitlyCopyable):
    var opacity: Float32
    var blend: Blend
    var blur: Float32
    var clip_radius: Float32
    var clip_curve: ClipCurve

    @staticmethod
    def default() -> LayerSpec:
        return LayerSpec(1.0, Blend.SourceOver, 0.0, 0.0, ClipCurve.Circular)


enum LayerFilter(Copyable, ImplicitlyCopyable, Equatable):
    case Linear
    case Nearest
    case Sharp

    def as_u8(self) -> UInt8:
        match self:
            case LayerFilter.Linear:
                return 0
            case LayerFilter.Nearest:
                return 1
            case LayerFilter.Sharp:
                return 2

    @staticmethod
    def from_u8(raw: UInt8) -> Optional[LayerFilter]:
        if raw == 0:
            return LayerFilter.Linear
        if raw == 1:
            return LayerFilter.Nearest
        if raw == 2:
            return LayerFilter.Sharp
        return None

    def is_linear(self) -> Bool:
        return self == LayerFilter.Linear


def layer_mip_level_count(width: UInt32, height: UInt32) -> UInt32:
    var max_dim = width if width > height else height
    if max_dim <= 1:
        return 1
    var n = UInt32(0)
    var v = max_dim
    while v > 1:
        v >>= 1
        n += 1
    return n + 1


def encode_signed_clip_radius(radius: Float32, curve: ClipCurve) -> Float32:
    """Zero, negative and non-finite radii are +0.0; Continuous negates a positive radius."""
    if not isfinite(radius) or radius <= 0.0:
        return 0.0
    if curve == ClipCurve.Circular:
        return radius
    return -radius
