# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/snap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Two-edge 1/64 device-pixel snapping.

Snap both edges, then derive the size. Rust `f32::round` (half away from zero) is `math.round_away`;
`[f32; 4]` edges are `SIMD[float32, 4]`.
"""
from std.math import isfinite
from std.memory import bitcast
from rune_motion.math import round_away
from rune_motion.value import Rect

comptime E4 = SIMD[DType.float32, 4]


def _bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


@fieldwise_init
struct SnapScale(Copyable, ImplicitlyCopyable):
    """Precomputed 1/64 device-pixel snapping factor for a single `scale`."""
    var _scale: Float32
    var _q: Float32  # 64 * scale, or 0 when disabled
    var _inv_q_pow2: Float32  # exact 1/q for power-of-two scales, else 0

    @staticmethod
    def new(scale: Float32) -> SnapScale:
        if (not isfinite(scale)) or scale <= 0.0:
            return SnapScale(scale, 0.0, 0.0)
        var q = Float32(64.0) * scale
        if not isfinite(q):
            return SnapScale(scale, 0.0, 0.0)
        var s_bits = _bits(scale)
        var q_bits = _bits(q)
        var q_exp = q_bits >> 23
        var inv = Float32(0.0)
        if (s_bits & 0x007FFFFF) == 0 and (q_bits & 0x007FFFFF) == 0 and q_exp >= 1 and q_exp <= 253:
            inv = bitcast[DType.float32](UInt32(0x7F000000) - q_bits)
        return SnapScale(scale, q, inv)

    def scale(self) -> Float32:
        return self._scale

    def q(self) -> Float32:
        return self._q

    def is_pow2(self) -> Bool:
        return self._inv_q_pow2 != 0.0

    def inv_q_pow2(self) -> Float32:
        return self._inv_q_pow2

    def inv_scale_pow2(self) -> Float32:
        return self._inv_q_pow2 * 64.0

    @staticmethod
    def grid_pow2(v: Float32, q: Float32, inv_q: Float32) -> Float32:
        if not isfinite(v):
            return 0.0
        var scaled = v * q
        if not isfinite(scaled):
            return v
        var snapped = round_away(scaled) * inv_q
        return snapped if isfinite(snapped) else v

    @staticmethod
    def grid_div(v: Float32, q: Float32) -> Float32:
        if not isfinite(v):
            return 0.0
        var scaled = v * q
        if not isfinite(scaled):
            return v
        var snapped = round_away(scaled) / q
        return snapped if isfinite(snapped) else v

    def grid(self, v: Float32) -> Float32:
        if self._inv_q_pow2 != 0.0:
            return SnapScale.grid_pow2(v, self._q, self._inv_q_pow2)
        if self._q != 0.0:
            return SnapScale.grid_div(v, self._q)
        return v if isfinite(v) else Float32(0.0)

    def snap_edges_raw(self, e: E4) -> E4:
        var out = E4(0)
        for i in range(4):
            out[i] = self.grid(e[i])
        return out

    def snap_edges(self, e: E4) -> Rect:
        var s = self.snap_edges_raw(e)
        return Rect.from_edges(s[0], s[1], s[2], s[3])

    def snap_rect(self, r: Rect) -> Rect:
        return self.snap_edges(r.edges())


def grid(v: Float32, scale: Float32) -> Float32:
    return SnapScale.new(scale).grid(v)


def snap_rect(r: Rect, scale: Float32) -> Rect:
    return SnapScale.new(scale).snap_rect(r)


def snap_edges(e: E4, scale: Float32) -> Rect:
    return SnapScale.new(scale).snap_edges(e)
