# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/shade/clip.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The `clip.wgsl` alpha on the CPU: soft-edge fade ramps, explicit fade stops and rounded clip.

Not ported: the spatial-node mask chain (`Clip::of_spatial`); instances with a non-zero spatial id
are drawn with their own clip only.
"""
from rune_paint.types import V4, U4
from rune_paint.instance import Instance
from rune_paint.pack import unpack_clip_radii
from rune_paint.f16 import f16_bits_to_f32
from rune_cpu_boot.shade import clamp01, sd_rounded


def ramp(d: Float32, fade: Float32) -> Float32:
    if fade == 0.0:
        return clamp01(d + 0.5)
    var x = clamp01(d / abs(fade))
    if fade < 0.0:
        return x
    return x * x * (3.0 - 2.0 * x)


def ramp_stops(d: Float32, fade: Float32, ts: V4, ys: V4) -> Float32:
    if fade == 0.0:
        return clamp01(d + 0.5)
    var w = abs(fade)
    if d >= w:
        return 1.0
    if d <= 0.0:
        return 0.0
    var x = d / w
    var px = Float32(0.0)
    var py = Float32(0.0)
    for k in range(4):
        var nx = ts[k]
        var ny = ys[k]
        if x <= nx:
            var span = nx - px
            if span > 1e-6:
                return py + (ny - py) * ((x - px) / span)
            return ny
        px = nx
        py = ny
    return 1.0


@fieldwise_init
struct Clip(Copyable, ImplicitlyCopyable):
    """An instance's clip, decoded once (`clip_alpha_stops`'s inputs)."""
    var rect: V4
    var plain: Bool
    var fade: V4
    var offset: V4
    var is_stops: SIMD[DType.bool, 4]
    var ts: V4
    var ys: V4
    var has_radii: Bool
    var radii: V4

    @staticmethod
    def of(i: Instance) -> Clip:
        return Clip.of_stops(i, SIMD[DType.float32, 2](0.0, 0.0))

    @staticmethod
    def of_stops(i: Instance, stops: SIMD[DType.float32, 2]) -> Clip:
        var f = i.fade
        var rect = i.clip
        if f[0] == 0 and f[1] == 0 and f[2] == 0 and f[3] == 0:
            return Clip(rect, True, V4(0), V4(0), SIMD[DType.bool, 4](fill=False), V4(0, 0, 0, 1), V4(0, 0, 0, 1), False, V4(0))
        var ts = V4(0, 0, 0, 1)
        var ys = V4(0, 0, 0, 1)
        if (f[2] & 0x80808080) != 0:
            var lo = UInt32(stops[0] + 0.5)
            var hi = UInt32(stops[1] + 0.5)
            ts = V4(
                Float32(lo & 0xFF) * (1.0 / 200.0),
                Float32((lo >> 16) & 0xFF) * (1.0 / 200.0),
                Float32((hi >> 8) & 0xFF) * (1.0 / 200.0),
                1.0,
            )
            ys = V4(
                Float32((lo >> 8) & 0xFF) * (1.0 / 200.0),
                Float32(hi & 0xFF) * (1.0 / 200.0),
                Float32((hi >> 16) & 0xFF) * (1.0 / 200.0),
                1.0,
            )
        var fade = V4(
            f16_bits_to_f32(UInt16(f[0] & 0xFFFF)),
            f16_bits_to_f32(UInt16(f[0] >> 16)),
            f16_bits_to_f32(UInt16(f[1] & 0xFFFF)),
            f16_bits_to_f32(UInt16(f[1] >> 16)),
        )
        var offset = V4(0)
        var is_stops = SIMD[DType.bool, 4](fill=False)
        for e in range(4):
            offset[e] = Float32((f[2] >> UInt32(e * 8)) & 0x7F) / 127.0
            is_stops[e] = ((f[2] >> UInt32(e * 8)) & 0x80) != 0
        var radii = V4(0)
        if f[3] != 0:
            radii = unpack_clip_radii(f[3])
        return Clip(rect, False, fade, offset, is_stops, ts, ys, f[3] != 0, radii)

    def edge_alpha(self, edge: Int, d: Float32) -> Float32:
        var f = self.fade[edge]
        var o = self.offset[edge]
        var stops = self.is_stops[edge]
        if o >= 1.0:
            return ramp(d, 0.0)
        elif o > 0.0:
            var shifted = d + o * abs(f)
            var r = ramp_stops(shifted, f, self.ts, self.ys) if stops else ramp(shifted, f)
            return min(ramp(d, 0.0), r)
        elif stops:
            return ramp_stops(d, f, self.ts, self.ys)
        return ramp(d, f)

    def alpha(self, px: Float32, py: Float32) -> Float32:
        """`clip_alpha_stops` at `(px, py)`."""
        var c = self.rect
        if not (c[2] > c[0] and c[3] > c[1]):
            return 0.0
        if self.plain:
            return clamp01(px - c[0] + 0.5) * clamp01(py - c[1] + 0.5) * clamp01(c[2] - px + 0.5) * clamp01(c[3] - py + 0.5)
        var hard = V4(px - c[0], py - c[1], c[2] - px, c[3] - py)
        var a = Float32(1.0)
        for edge in range(4):
            a *= self.edge_alpha(edge, hard[edge])
        if self.has_radii:
            var hx = (c[2] - c[0]) * 0.5
            var hy = (c[3] - c[1]) * 0.5
            a *= clamp01(0.5 - sd_rounded(px - c[0] - hx, py - c[1] - hy, hx, hy, self.radii))
        return a

    def vertical_alpha(self, y: Float32) -> Float32:
        """Constant vertical clip alpha on scanline `y` (`top * bottom`)."""
        var c = self.rect
        if not (c[2] > c[0] and c[3] > c[1]):
            return 0.0
        if self.plain:
            return clamp01(y - c[1] + 0.5) * clamp01(c[3] - y + 0.5)
        return self.edge_alpha(1, y - c[1]) * self.edge_alpha(3, c[3] - y)

    def inset(self) -> V4:
        """How far in from each edge (left, top, right, bottom) the clip is whole."""
        if self.plain:
            return V4(0.5)
        var out = V4(0)
        for e in range(4):
            if self.offset[e] >= 1.0 or self.fade[e] == 0.0:
                out[e] = 0.5
            else:
                out[e] = max(abs(self.fade[e]), Float32(0.5))
        return out
