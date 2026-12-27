# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/instance/pack.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fade-word, signed clip-radius and 64-bit payload packing codecs for `Instance`."""
from std.math import isfinite, isinf, isnan
from rune_paint.f16 import f16_bits_to_f32, f32_to_f16_bits
from rune_paint.types import V4, U4, round_away
import rune_paint.shader_consts as sc

comptime STOP_FADE_BIAS: Float32 = 131072.0


@always_inline
def _pack_edge(w_in: Float32, distance: Float32) -> Tuple[UInt32, UInt8]:
    if isnan(w_in):
        return (UInt32(0), UInt8(0))
    var is_stops = isfinite(w_in) and w_in > STOP_FADE_BIAS
    var raw_w = w_in - STOP_FADE_BIAS if is_stops else w_in
    var half = UInt32(f32_to_f16_bits(min(max(raw_w, Float32(-65504.0)), Float32(65504.0))))
    var w = abs(raw_w)
    var offset: Float32
    if w <= 0.0 or isnan(distance):
        offset = 0.0
    elif isinf(w):
        offset = 1.0 if (isinf(distance) and distance > 0.0) else 0.0
    else:
        offset = min(max(distance / w, Float32(0.0)), Float32(1.0))
    var q = UInt32(offset * 127.0 + 0.5)
    var byte = UInt8(min(q, UInt32(127)))
    if is_stops:
        byte = byte | 0x80
    return (half, byte)


def pack_fade(width: V4, origin: V4, clip: V4) -> U4:
    """Packs per-edge fade widths (LTRB; negative = linear ramp) and inward origin offsets."""
    if (bitcast_u32(width[0]) | bitcast_u32(width[1]) | bitcast_u32(width[2]) | bitcast_u32(width[3])) == 0:
        return U4(0)
    var e0 = _pack_edge(width[0], clip[0] - origin[0])
    var e1 = _pack_edge(width[1], clip[1] - origin[1])
    var e2 = _pack_edge(width[2], origin[2] - clip[2])
    var e3 = _pack_edge(width[3], origin[3] - clip[3])
    var bytes = UInt32(e0[1]) | (UInt32(e1[1]) << 8) | (UInt32(e2[1]) << 16) | (UInt32(e3[1]) << 24)
    return U4(e0[0] | (e1[0] << 16), e2[0] | (e3[0] << 16), bytes, 0)


def unpack_fade(fade: U4) -> Tuple[V4, V4]:
    var widths = V4(0)
    var offs = V4(0)
    for e in range(4):
        var word = fade[e // 2] >> UInt32((e % 2) * 16)
        widths[e] = f16_bits_to_f32(UInt16(word & 0xFFFF))
        offs[e] = Float32((fade[2] >> UInt32(e * 8)) & 0x7F) / 127.0
    return (widths, offs)


def pack_clip_radii(clip: V4, radii: V4) -> UInt32:
    """Packs per-corner signed clip radii [tl, tr, br, bl] into `Instance.fade[3]`."""
    var uniform_max = bitcast_f32(sc.CLIP_RADII_MIXED_TAG - 1)
    var lane_max = Float32(sc.CLIP_RADII_LANE_MASK)
    var fine_max = lane_max * sc.CLIP_RADII_FINE_STEP
    var inv_coarse = Float32(1.0) / sc.CLIP_RADII_COARSE_STEP
    var inv_fine = Float32(1.0) / sc.CLIP_RADII_FINE_STEP
    var w = max(clip[2] - clip[0], Float32(0.0))
    var h = max(clip[3] - clip[1], Float32(0.0))
    var half = min(min(w, h) * 0.5, uniform_max)
    var clamped = V4(0)
    for k in range(4):
        var radius = radii[k]
        var r = Float32(0.0) if isnan(radius) else min(abs(radius), half)
        if r == 0.0:
            clamped[k] = 0.0
        elif radius < 0.0:
            clamped[k] = -r
        else:
            clamped[k] = r
    if clamped[0] == clamped[1] and clamped[1] == clamped[2] and clamped[2] == clamped[3]:
        if clamped[0] == 0.0:
            return 0
        return bitcast_u32(clamped[0])
    var continuous = clamped[0] < 0.0 or clamped[1] < 0.0 or clamped[2] < 0.0 or clamped[3] < 0.0
    var max_r = Float32(0.0)
    for k in range(4):
        max_r = max(max_r, abs(clamped[k]))
    var coarse = max_r > fine_max
    var inv_step = inv_coarse if coarse else inv_fine
    var lanes = UInt32(0)
    for idx in range(4):
        var q = min(max(round_away(abs(clamped[idx]) * inv_step), Float32(0.0)), lane_max)
        lanes |= UInt32(q) << (UInt32(idx) * sc.CLIP_RADII_LANE_BITS)
    if lanes == 0:
        return 0
    var out = sc.CLIP_RADII_MIXED_TAG | lanes
    if continuous:
        out |= sc.CLIP_RADII_CONTINUOUS_BIT
    if coarse:
        out |= sc.CLIP_RADII_COARSE_BIT
    return out


def unpack_clip_radii(w: UInt32) -> V4:
    if w == 0:
        return V4(0)
    if (w & sc.CLIP_RADII_MIXED_TAG) != sc.CLIP_RADII_MIXED_TAG:
        return V4(bitcast_f32(w))
    var step = sc.CLIP_RADII_COARSE_STEP if (w & sc.CLIP_RADII_COARSE_BIT) != 0 else sc.CLIP_RADII_FINE_STEP
    var sign = Float32(-1.0) if (w & sc.CLIP_RADII_CONTINUOUS_BIT) != 0 else Float32(1.0)
    var out = V4(0)
    for idx in range(4):
        var q = (w >> (UInt32(idx) * sc.CLIP_RADII_LANE_BITS)) & sc.CLIP_RADII_LANE_MASK
        out[idx] = 0.0 if q == 0 else Float32(q) * step * sign
    return out


def pack_u64_f32(v: UInt64) -> V4:
    """Packs a 64-bit integer into four exact 16-bit integer floats."""
    var out = V4(0)
    for i in range(4):
        out[i] = Float32((v >> UInt64(i * 16)) & 0xFFFF)
    return out


def unpack_u64_f32(a: V4) -> UInt64:
    var out = UInt64(0)
    for i in range(4):
        out |= (UInt64(UInt32(a[i])) & 0xFFFF) << UInt64(i * 16)
    return out


@always_inline
def bitcast_u32(x: Float32) -> UInt32:
    from std.memory import bitcast
    return bitcast[DType.uint32](x)


@always_inline
def bitcast_f32(x: UInt32) -> Float32:
    from std.memory import bitcast
    return bitcast[DType.float32](x)
