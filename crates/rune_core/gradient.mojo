# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/gradient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linear gradients for painting text fills and future vector fills.

Stops are held in parallel lists (`positions`, `colors`). `sort_by_u64_key_stable` and
`f32_sort_key` come from rune-alloc upstream; the little that gradient needs is inlined here.
"""
from std.math import isfinite, sin, cos, isnan
from std.memory import bitcast
from rune_core.color import Color, V4, hash_bits, to_radians

comptime MAX_GRADIENT_STOPS = 16
comptime PI_F32: Float32 = 3.14159274101257324
comptime FRAC_PI_2_F32: Float32 = 1.57079637050628662


def f32_sort_key(v: Float32) -> UInt32:
    """Unsigned order matches `f32::total_cmp`."""
    var bits = bitcast[DType.uint32](v)
    var mask = UInt32(0xFFFFFFFF) if (bits & (UInt32(1) << 31)) != 0 else (UInt32(1) << 31)
    return bits ^ mask


def norm_zero(v: Float32) -> Float32:
    if v == 0.0:
        return 0.0
    return v


struct Gradient(Copyable, Equatable):
    var _angle: Float32
    var _positions: List[Float32]
    var _colors: List[Color]

    def __init__(out self):
        self._angle = 0.0
        self._positions = List[Float32]()
        self._colors = List[Color]()

    def __eq__(self, o: Gradient) -> Bool:
        if self._angle != o._angle or len(self._positions) != len(o._positions):
            return False
        for i in range(len(self._positions)):
            if self._positions[i] != o._positions[i] or self._colors[i] != o._colors[i]:
                return False
        return True

    def __ne__(self, o: Gradient) -> Bool:
        return not (self == o)

    @staticmethod
    def linear(angle: Float32, positions: List[Float32], colors: List[Color]) -> Gradient:
        """Stops are `(position, colour)` pairs held as two parallel lists."""
        var g = Gradient()
        if not isfinite(angle):
            return g^
        var np = List[Float32]()
        var nc = List[Color]()
        for i in range(len(positions)):
            var t = positions[i]
            if isfinite(t):
                np.append(norm_zero(min(max(t, Float32(0.0)), Float32(1.0))))
                nc.append(colors[i])
        if len(np) == 0:
            return g^
        # Stable insertion sort: CSS hard stops sharing a position keep input order.
        for i in range(1, len(np)):
            var tp = np[i]
            var tc = nc[i]
            var j = i
            while j > 0 and f32_sort_key(np[j - 1]) > f32_sort_key(tp):
                np[j] = np[j - 1]
                nc[j] = nc[j - 1]
                j -= 1
            np[j] = tp
            nc[j] = tc
        while len(np) > MAX_GRADIENT_STOPS:
            _ = np.pop()
            _ = nc.pop()
        if len(np) == 1:
            var c = nc[0]
            np[0] = 0.0
            np.append(1.0)
            nc.append(c)
        g._angle = norm_zero(angle)
        g._positions = np^
        g._colors = nc^
        return g^

    @staticmethod
    def linear_deg(degrees: Float32, positions: List[Float32], colors: List[Color]) -> Gradient:
        return Gradient.linear(to_radians(degrees), positions, colors)

    @staticmethod
    def vertical(top: Color, bottom: Color) -> Gradient:
        return Gradient.linear(PI_F32, [0.0, 1.0], [top, bottom])

    @staticmethod
    def horizontal(left: Color, right: Color) -> Gradient:
        return Gradient.linear(FRAC_PI_2_F32, [0.0, 1.0], [left, right])

    def is_empty(self) -> Bool:
        return len(self._positions) == 0

    def angle(self) -> Float32:
        return self._angle

    def stop_count(self) -> Int:
        return len(self._positions)

    def stop_t(self, i: Int) -> Float32:
        return self._positions[i]

    def stop_color(self, i: Int) -> Color:
        return self._colors[i]

    def mirror_x(mut self):
        self._angle = norm_zero(-self._angle)

    def _premul(self, c: Color, srgb: Bool) -> V4:
        if srgb:
            return c.premul_srgb(1.0)
        return c.premul(1.0)

    def sample(self, t_in: Float32, srgb: Bool) -> V4:
        """Premultiplied colour at normalized position `t` (sRGB-encoded if `srgb`)."""
        var n = len(self._positions)
        if n == 0:
            return V4(0.0)
        var t = min(max(t_in, Float32(0.0)), Float32(1.0)) if not isnan(t_in) else t_in
        if t <= self._positions[0]:
            return self._premul(self._colors[0], srgb)
        for i in range(n - 1):
            var t0 = self._positions[i]
            var t1 = self._positions[i + 1]
            if t <= t1:
                if t1 <= t0 + 1e-6:
                    return self._premul(self._colors[i + 1], srgb)
                var u = min(max((t - t0) / (t1 - t0), Float32(0.0)), Float32(1.0))
                var a = self._premul(self._colors[i], srgb)
                var b = self._premul(self._colors[i + 1], srgb)
                return V4(
                    a[0] + (b[0] - a[0]) * u,
                    a[1] + (b[1] - a[1]) * u,
                    a[2] + (b[2] - a[2]) * u,
                    a[3] + (b[3] - a[3]) * u,
                )
        return self._premul(self._colors[n - 1], srgb)

    def sample_box(self, pos_x: Float32, pos_y: Float32, bounds: V4, srgb: Bool) -> V4:
        """Premultiplied colour at point `pos` inside `bounds` (`[x, y, w, h]`)."""
        if len(self._positions) == 0:
            return V4(0.0)
        var s = sin(self._angle)
        var c = cos(self._angle)
        var dx = s
        var dy = -c
        var span = max(abs(dx) * bounds[2] + abs(dy) * bounds[3], Float32(1e-3))
        var cx = bounds[0] + bounds[2] * 0.5
        var cy = bounds[1] + bounds[3] * 0.5
        var t = 0.5 + ((pos_x - cx) * dx + (pos_y - cy) * dy) / span
        return self.sample(t, srgb)
