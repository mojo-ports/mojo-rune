# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/blend_mode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hardware-expressible compositing and blend modes shared by GPU and software blenders.

All equations operate on premultiplied RGBA `(Sr, Sg, Sb, Sa)` over premultiplied destination.
"""
from std.math import isfinite
from std.memory import bitcast

comptime V4 = SIMD[DType.float32, 4]
comptime ROUND_MAGIC: Float32 = 12582912.0


enum Blend(Copyable, ImplicitlyCopyable):
    """How a scope combines its contents (lib.rs `Blend`)."""
    case SourceOver
    case PlusLighter


def _clamp(x: Float32, lo: Float32, hi: Float32) -> Float32:
    return min(max(x, lo), hi)


def quantize_u8(v: Float32) -> UInt8:
    if not isfinite(v):
        return 0
    var x = _clamp(v, 0.0, 255.0) + ROUND_MAGIC
    return UInt8(bitcast[DType.uint32](x) & 0xFF)


def steps_u8(v: Float32) -> Float32:
    if not isfinite(v):
        return 0.0
    return (_clamp(v * 255.0, 0.0, 255.0) + ROUND_MAGIC) - ROUND_MAGIC


enum BlendMode(Copyable, ImplicitlyCopyable, Equatable):
    case Normal
    case PlusLighter
    case Multiply
    case Screen
    case Darken
    case Lighten
    case DstOver
    case SrcAtop
    case DstOut
    case Xor
    case SrcIn
    case DstIn

    comptime COUNT = 12

    @staticmethod
    def SRC_OVER() -> BlendMode:
        return BlendMode.Normal

    @staticmethod
    def ADD() -> BlendMode:
        return BlendMode.PlusLighter

    @staticmethod
    def from_blend(blend: Blend) -> BlendMode:
        match blend:
            case Blend.SourceOver:
                return BlendMode.Normal
            case Blend.PlusLighter:
                return BlendMode.PlusLighter

    @staticmethod
    def all() -> List[BlendMode]:
        var v = List[BlendMode]()
        for i in range(12):
            v.append(BlendMode.from_u8(UInt8(i)).value())
        return v^

    def as_u8(self) -> UInt8:
        match self:
            case BlendMode.Normal:
                return 0
            case BlendMode.PlusLighter:
                return 1
            case BlendMode.Multiply:
                return 2
            case BlendMode.Screen:
                return 3
            case BlendMode.Darken:
                return 4
            case BlendMode.Lighten:
                return 5
            case BlendMode.DstOver:
                return 6
            case BlendMode.SrcAtop:
                return 7
            case BlendMode.DstOut:
                return 8
            case BlendMode.Xor:
                return 9
            case BlendMode.SrcIn:
                return 10
            case BlendMode.DstIn:
                return 11

    @staticmethod
    def from_u8(raw: UInt8) -> Optional[BlendMode]:
        if raw == 0:
            return Optional[BlendMode](BlendMode.Normal)
        if raw == 1:
            return Optional[BlendMode](BlendMode.PlusLighter)
        if raw == 2:
            return Optional[BlendMode](BlendMode.Multiply)
        if raw == 3:
            return Optional[BlendMode](BlendMode.Screen)
        if raw == 4:
            return Optional[BlendMode](BlendMode.Darken)
        if raw == 5:
            return Optional[BlendMode](BlendMode.Lighten)
        if raw == 6:
            return Optional[BlendMode](BlendMode.DstOver)
        if raw == 7:
            return Optional[BlendMode](BlendMode.SrcAtop)
        if raw == 8:
            return Optional[BlendMode](BlendMode.DstOut)
        if raw == 9:
            return Optional[BlendMode](BlendMode.Xor)
        if raw == 10:
            return Optional[BlendMode](BlendMode.SrcIn)
        if raw == 11:
            return Optional[BlendMode](BlendMode.DstIn)
        return None

    def is_normal(self) -> Bool:
        return self == BlendMode.Normal

    def preserves_transparent_source(self) -> Bool:
        return not (self == BlendMode.Darken or self == BlendMode.SrcIn or self == BlendMode.DstIn)

    def name(self) -> String:
        match self:
            case BlendMode.Normal:
                return "normal"
            case BlendMode.PlusLighter:
                return "plus-lighter"
            case BlendMode.Multiply:
                return "multiply"
            case BlendMode.Screen:
                return "screen"
            case BlendMode.Darken:
                return "darken"
            case BlendMode.Lighten:
                return "lighten"
            case BlendMode.DstOver:
                return "dst-over"
            case BlendMode.SrcAtop:
                return "src-atop"
            case BlendMode.DstOut:
                return "dst-out"
            case BlendMode.Xor:
                return "xor"
            case BlendMode.SrcIn:
                return "src-in"
            case BlendMode.DstIn:
                return "dst-in"

    def blend_premul_f32(self, src: V4, dst: V4) -> V4:
        """Unclamped premultiplied RGBA float equation (src over dst)."""
        var sr = src[0]
        var sg = src[1]
        var sb = src[2]
        var sa = src[3]
        var dr = dst[0]
        var dg = dst[1]
        var db = dst[2]
        var da = dst[3]
        var inv_sa = 1.0 - sa
        var inv_da = 1.0 - da
        match self:
            case BlendMode.Normal:
                return V4(sr + dr * inv_sa, sg + dg * inv_sa, sb + db * inv_sa, sa + da * inv_sa)
            case BlendMode.PlusLighter:
                return V4(sr + dr, sg + dg, sb + db, sa + da)
            case BlendMode.Multiply:
                return V4(sr * dr + dr * inv_sa, sg * dg + dg * inv_sa, sb * db + db * inv_sa, sa + da * inv_sa)
            case BlendMode.Screen:
                return V4(sr + dr * (1.0 - sr), sg + dg * (1.0 - sg), sb + db * (1.0 - sb), sa + da * inv_sa)
            case BlendMode.Darken:
                return V4(min(sr, dr), min(sg, dg), min(sb, db), sa + da * inv_sa)
            case BlendMode.Lighten:
                return V4(max(sr, dr), max(sg, dg), max(sb, db), sa + da * inv_sa)
            case BlendMode.DstOver:
                return V4(sr * inv_da + dr, sg * inv_da + dg, sb * inv_da + db, sa * inv_da + da)
            case BlendMode.SrcAtop:
                return V4(sr * da + dr * inv_sa, sg * da + dg * inv_sa, sb * da + db * inv_sa, da)
            case BlendMode.DstOut:
                return V4(dr * inv_sa, dg * inv_sa, db * inv_sa, da * inv_sa)
            case BlendMode.Xor:
                return V4(
                    sr * inv_da + dr * inv_sa,
                    sg * inv_da + dg * inv_sa,
                    sb * inv_da + db * inv_sa,
                    sa * inv_da + da * inv_sa,
                )
            case BlendMode.SrcIn:
                return V4(sr * da, sg * da, sb * da, sa * da)
            case BlendMode.DstIn:
                return V4(dr * sa, dg * sa, db * sa, da * sa)

    def blend_premul_unorm(self, src: V4, dst: V4) -> V4:
        """Clamped `[0, 1]` equation for UNORM targets. Non-finite inputs clamp to 0."""
        var s = V4(0.0)
        var d = V4(0.0)
        for i in range(4):
            s[i] = _clamp(src[i], 0.0, 1.0) if isfinite(src[i]) else 0.0
            d[i] = _clamp(dst[i], 0.0, 1.0) if isfinite(dst[i]) else 0.0
        var o = self.blend_premul_f32(s, d)
        return V4(_clamp(o[0], 0.0, 1.0), _clamp(o[1], 0.0, 1.0), _clamp(o[2], 0.0, 1.0), _clamp(o[3], 0.0, 1.0))

    def blend_bgra_u8(self, mut dst: SIMD[DType.uint8, 4], src_rgba: V4):
        """Blends premultiplied RGBA `src_rgba` over a `Bgra8Unorm` pixel `[b, g, r, a]` in place."""
        var s = V4(steps_u8(src_rgba[2]), steps_u8(src_rgba[1]), steps_u8(src_rgba[0]), steps_u8(src_rgba[3]))
        var d = V4(Float32(dst[0]), Float32(dst[1]), Float32(dst[2]), Float32(dst[3]))
        var inv_sa = 1.0 - s[3] / 255.0
        var da_n = d[3] / 255.0
        var inv_da = 1.0 - da_n
        match self:
            case BlendMode.Normal:
                for ch in range(4):
                    dst[ch] = quantize_u8(s[ch] + d[ch] * inv_sa)
            case BlendMode.PlusLighter:
                for ch in range(4):
                    dst[ch] = quantize_u8(s[ch] + d[ch])
            case BlendMode.Multiply:
                for ch in range(3):
                    dst[ch] = quantize_u8(s[ch] * (d[ch] / 255.0) + d[ch] * inv_sa)
                dst[3] = quantize_u8(s[3] + d[3] * inv_sa)
            case BlendMode.Screen:
                for ch in range(3):
                    dst[ch] = quantize_u8(s[ch] + d[ch] * (1.0 - s[ch] / 255.0))
                dst[3] = quantize_u8(s[3] + d[3] * inv_sa)
            case BlendMode.Darken:
                for ch in range(3):
                    dst[ch] = quantize_u8(min(s[ch], d[ch]))
                dst[3] = quantize_u8(s[3] + d[3] * inv_sa)
            case BlendMode.Lighten:
                for ch in range(3):
                    dst[ch] = quantize_u8(max(s[ch], d[ch]))
                dst[3] = quantize_u8(s[3] + d[3] * inv_sa)
            case BlendMode.DstOver:
                for ch in range(4):
                    dst[ch] = quantize_u8(s[ch] * inv_da + d[ch])
            case BlendMode.SrcAtop:
                for ch in range(3):
                    dst[ch] = quantize_u8(s[ch] * da_n + d[ch] * inv_sa)
            case BlendMode.DstOut:
                for ch in range(4):
                    dst[ch] = quantize_u8(d[ch] * inv_sa)
            case BlendMode.Xor:
                for ch in range(4):
                    dst[ch] = quantize_u8(s[ch] * inv_da + d[ch] * inv_sa)
            case BlendMode.SrcIn:
                for ch in range(4):
                    dst[ch] = quantize_u8(s[ch] * da_n)
            case BlendMode.DstIn:
                var sa_n = s[3] / 255.0
                for ch in range(4):
                    dst[ch] = quantize_u8(d[ch] * sa_n)
