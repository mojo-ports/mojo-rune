# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/fill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-lane version of outline/cover.rs and outline/fill.rs.

Use --fp-mode contract=off for the same f32 rounding as Rust.
"""
from std.math import sqrt
from rune_text_raster.outline.mod import V2
from rune_text_raster.windfoil.build import Built


def _clip(x: Float32, lo: Float32, hi: Float32) -> Float32:
    return min(max(x, lo), hi)


def _lane(a2: Float32, a1: Float32, q1: Float32, q3: Float32, v: Float32) -> Float32:
    var rising = q3 >= q1
    var sg = Float32(1) if rising else Float32(-1)
    var c = q1 - v
    if c * sg >= 0:
        return 0
    if (q3 - v) * sg <= 0:
        return 1
    var sq = sqrt(max(a1 * a1 - 4 * a2 * c, Float32(0)))
    var qq = -0.5 * (a1 + (sq if a1 >= 0 else -sq))
    var first = (a1 < 0) == rising
    var den = a2 if first else qq
    if den == 0:
        return 0
    return _clip((qq if first else c) / den, 0, 1)


@fieldwise_init
struct Row(Copyable, ImplicitlyCopyable):
    var x: V2
    var right: Float32
    var a: V2
    var b: V2
    var c: V2
    var t: V2

    def integrate_x(self, lx: Float32) -> Float32:
        if self.t[1] <= self.t[0]:
            return 0
        var origin = V2(lx, 0)
        var q1 = self.a - origin
        var q2 = self.b - origin
        var q3 = self.c - origin
        var a2 = q1 - 2 * q2 + q3
        var a1 = 2 * (q2 - q1)
        var rising = q3[0] >= q1[0]
        var edge = Float32(-0.5) if rising else Float32(0.5)
        var t1 = _clip(_lane(a2[0], a1[0], q1[0], q3[0], edge), self.t[0], self.t[1])
        var t2 = max(t1, _clip(_lane(a2[0], a1[0], q1[0], q3[0], -edge), self.t[0], self.t[1]))
        var tm = 0.5 * (t1 + t2)
        var d = 0.5 * (t2 - t1)
        var x_mid = (a2[0] * tm + a1[0]) * tm + q1[0] + 0.5
        var dm = 2 * a2 * tm + a1
        var inside = 2 * d * x_mid * dm[1] + (2 * d * d * d / 3) * (
            a2[0] * dm[1] + 2 * a2[1] * dm[0]
        )
        var left = t2 if rising else self.t[0]
        var right = self.t[1] if rising else t1
        return inside + (right - left) * (2 * a2[1] * (0.5 * (left + right)) + a1[1])


def _rows_in(g: Built, scale: Float32, radius: Float32, ly: Float32, mut rows: List[Row]):
    rows.clear()
    var last = len(g.offsets) - 2
    var low = ((ly - 0.5 - 2 * radius) / scale - g.bbox[1]) * g.inv_h
    var high = ((ly + 0.5) / scale - g.bbox[1]) * g.inv_h
    for band in range(Int(_clip(low, 0, Float32(last))), Int(_clip(high, 0, Float32(last))) + 1):
        var e0 = Float32(-3e38)
        var e1 = Float32(3e38)
        if last > 0:
            e0 = (g.bbox[1] + Float32(band) / g.inv_h) * scale
            e1 = (g.bbox[1] + Float32(band + 1) / g.inv_h) * scale
        for k in range(g.offsets[band], g.offsets[band + 1]):
            var e = g.elements[k]
            var move = e.start * radius
            var a = e.q.a.cast[DType.float32]() * scale + move
            var b = e.q.b.cast[DType.float32]() * scale + move
            var c = e.q.c.cast[DType.float32]() * scale + e.end * radius
            var wlo = Float32(-0.5)
            var whi = Float32(0.5)
            if e.connector:
                b = (a + c) * 0.5
            else:
                wlo = max(wlo, e0 + move[1] - ly)
                whi = min(whi, e1 + move[1] - ly)
            a[1] -= ly
            b[1] -= ly
            c[1] -= ly
            var lo = max(wlo, min(a[1], c[1]))
            var hi = min(whi, max(a[1], c[1]))
            if hi <= lo:
                continue
            var a2 = a[1] - 2 * b[1] + c[1]
            var a1 = 2 * (b[1] - a[1])
            var rising = c[1] >= a[1]
            var t = V2(
                _lane(a2, a1, a[1], c[1], lo if rising else hi),
                _lane(a2, a1, a[1], c[1], hi if rising else lo),
            )
            var x = V2(min(a[0], c[0]), max(a[0], c[0]))
            var right = _clip(c[1], wlo, whi) - _clip(a[1], wlo, whi)
            var i = len(rows)
            while i > 0 and rows[i - 1].x[0] > x[0]:
                i -= 1
            rows.insert(i, Row(x, right, a, b, c, t))


def byte(acc: Float32) -> UInt8:
    # Ties to even via the unit spacing at 2^23.
    return UInt8((min(abs(acc), Float32(1)) * 255 + 8388608) - 8388608)


def fill_mask(g: Built, scale: Float32, radius: Float32, pen: V2,
              width: Int, height: Int, at_x: Int = 0, at_y: Int = 0) -> List[UInt8]:
    var out_bytes = List[UInt8](capacity=width * height)
    var rows = List[Row]()
    var tail = List[Float32]()
    for y in range(height):
        var ly = (Float32(at_y) + pen[1]) - (Float32(at_y + y) + 0.5)
        _rows_in(g, scale, radius, ly, rows)
        # Suffix sums must be taken from right to left before the spanning
        # pieces are added in stable left-edge order.
        tail.resize(len(rows) + 1, 0)
        tail[len(rows)] = 0
        for j in range(len(rows)):
            var k = len(rows) - 1 - j
            tail[k] = tail[k + 1] + rows[k].right
        var started = 0
        for x in range(width):
            var lx = Float32(at_x + x) + 0.5 - (Float32(at_x) + pen[0])
            while started < len(rows) and rows[started].x[0] - lx < 0.5:
                started += 1
            var acc = tail[started]
            for i in range(started):
                if rows[i].x[1] - lx > -0.5:
                    acc += rows[i].integrate_x(lx)
            out_bytes.append(byte(acc))
    return out_bytes^
