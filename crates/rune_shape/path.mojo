# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flattened 2D path builder, circular-arc approximation, and arc-length sampling."""
from std.math import acos, atan2, ceil, cos, inf, isfinite, isnan, sin, sqrt
from std.memory import bitcast

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]
comptime MAX_ARC_STEP: Float64 = Float64(3.14159265358979323846 / 36.0)
comptime MAX_ARC_SEGMENTS: Int = 4096
comptime ARC_CHORD_TOLERANCE: Float64 = 0.25
comptime CURVE_TOLERANCE: Float32 = 0.1
comptime MAX_CURVE_SEGMENTS: Int = 256


def _f32_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def _mix_hash(h: UInt64, v: UInt64, k: UInt64) -> UInt64:
    var rot = (h << 5) | (h >> 59)
    return (rot ^ v) * k


@fieldwise_init
struct Subpath(Copyable):
    var points: List[V2]
    var closed: Bool

    def __init__(out self):
        self.points = List[V2]()
        self.closed = False


@fieldwise_init
struct PathSample(Copyable, ImplicitlyCopyable):
    var point: V2
    var tangent: V2
    var angle: Float32


def dist(a: V2, b: V2) -> Float32:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    return sqrt(dx * dx + dy * dy)


def _dist64(a: V2, b: V2) -> Float64:
    var dx = Float64(b[0]) - Float64(a[0])
    var dy = Float64(b[1]) - Float64(a[1])
    return sqrt(dx * dx + dy * dy)


def _curve_segments(control_length: Float32) -> Int:
    if isnan(control_length):
        return 0
    if control_length <= 0.0:
        return 1
    if not isfinite(control_length):
        return MAX_CURVE_SEGMENTS
    var count = ceil(sqrt(control_length / CURVE_TOLERANCE) * 0.5)
    if not isfinite(count) or count >= Float32(MAX_CURVE_SEGMENTS):
        return MAX_CURVE_SEGMENTS
    return max(1, Int(count))


def _sample_segment(a: V2, b: V2, length: Float64, t: Float32) -> PathSample:
    var dx = Float64(b[0]) - Float64(a[0])
    var dy = Float64(b[1]) - Float64(a[1])
    return PathSample(
        V2(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t),
        V2(Float32(dx / length), Float32(dy / length)),
        Float32(atan2(dy, dx)),
    )


struct Path(Copyable):
    var subpaths: List[Subpath]

    def __init__(out self):
        self.subpaths = List[Subpath]()

    @staticmethod
    def new() -> Path:
        return Path()

    @staticmethod
    def arc(center: V2, radius: Float32, start_angle: Float32, end_angle: Float32) -> Path:
        """Flattens a circular arc, with positive angles increasing clockwise in screen space."""
        if (
            not isfinite(center[0]) or not isfinite(center[1]) or not isfinite(radius) or radius <= 0.0
            or not isfinite(start_angle) or not isfinite(end_angle)
        ):
            return Path()
        var a0 = Float64(start_angle)
        var a1 = Float64(end_angle)
        var sweep = a1 - a0
        if not isfinite(sweep) or sweep == 0.0:
            return Path()
        var r = Float64(radius)
        var chord_step = MAX_ARC_STEP
        if r > ARC_CHORD_TOLERANCE:
            chord_step = 2.0 * acos(1.0 - min(ARC_CHORD_TOLERANCE / r, Float64(1.0)))
        var max_step = min(max(chord_step, Float64(1e-3)), MAX_ARC_STEP)
        var count_raw = ceil(abs(sweep) / max_step)
        var n = MAX_ARC_SEGMENTS
        if isfinite(count_raw) and count_raw < Float64(MAX_ARC_SEGMENTS):
            n = max(1, Int(count_raw))
        var points = List[V2]()
        for i in range(n + 1):
            var theta = a1
            if i != n:
                theta = a0 + sweep * (Float64(i) / Float64(n))
            var x = Float32(Float64(center[0]) + r * cos(theta))
            var y = Float32(Float64(center[1]) + r * sin(theta))
            if not isfinite(x) or not isfinite(y):
                return Path()
            points.append(V2(x, y))
        var sub = Subpath()
        sub.points = points^
        var result = Path()
        result.subpaths.append(sub^)
        return result^

    def is_empty(self) -> Bool:
        return len(self.subpaths) == 0

    def __eq__(self, o: Path) -> Bool:
        """Value equality (upstream PartialEq): float `==`, so NaN never equals itself."""
        if len(self.subpaths) != len(o.subpaths):
            return False
        for i in range(len(self.subpaths)):
            if self.subpaths[i].closed != o.subpaths[i].closed:
                return False
            var a = self.subpaths[i].points.copy()
            var b = o.subpaths[i].points.copy()
            if len(a) != len(b):
                return False
            for j in range(len(a)):
                if a[j][0] != b[j][0] or a[j][1] != b[j][1]:
                    return False
        return True

    def eq_bits(self, o: Path) -> Bool:
        """Exact bitwise equality across subpaths, closed flags, and vertex coordinates."""
        if len(self.subpaths) != len(o.subpaths):
            return False
        for i in range(len(self.subpaths)):
            if self.subpaths[i].closed != o.subpaths[i].closed:
                return False
            var a = self.subpaths[i].points.copy()
            var b = o.subpaths[i].points.copy()
            if len(a) != len(b):
                return False
            for j in range(len(a)):
                if _f32_bits(a[j][0]) != _f32_bits(b[j][0]) or _f32_bits(a[j][1]) != _f32_bits(b[j][1]):
                    return False
        return True

    def hash_bits(self) -> UInt64:
        """Hash over the same fields as `eq_bits` (upstream hash_bits: rotate, xor, multiply)."""
        comptime K: UInt64 = 0x517cc1b727220a95
        var h = _mix_hash(UInt64(0), UInt64(len(self.subpaths)), K)
        for i in range(len(self.subpaths)):
            h = _mix_hash(h, UInt64(1) if self.subpaths[i].closed else UInt64(0), K)
            h = _mix_hash(h, UInt64(len(self.subpaths[i].points)), K)
            for j in range(len(self.subpaths[i].points)):
                var p = self.subpaths[i].points[j]
                var bits = UInt64(_f32_bits(p[0])) | (UInt64(_f32_bits(p[1])) << 32)
                h = _mix_hash(h, bits, K)
        return h

    def _last(self) -> V2:
        if len(self.subpaths) > 0:
            ref sub = self.subpaths[len(self.subpaths) - 1]
            if len(sub.points) > 0:
                return sub.points[len(sub.points) - 1]
        return V2(0.0)

    def _ensure_current(mut self):
        if len(self.subpaths) == 0:
            var sub = Subpath()
            sub.points.append(V2(0.0))
            self.subpaths.append(sub^)
            return
        if self.subpaths[len(self.subpaths) - 1].closed:
            var last = self._last()
            var sub = Subpath()
            sub.points.append(last)
            self.subpaths.append(sub^)

    def _push_move_to(mut self, p: V2):
        if len(self.subpaths) > 0:
            ref last_sub = self.subpaths[len(self.subpaths) - 1]
            if len(last_sub.points) == 1 and not last_sub.closed:
                last_sub.points[0] = p
                return
        var sub = Subpath()
        sub.points.append(p)
        self.subpaths.append(sub^)

    def _push_line_to(mut self, p: V2):
        self._ensure_current()
        ref sub = self.subpaths[len(self.subpaths) - 1]
        sub.points.append(p)

    def move_to(var self, p: V2) -> Path:
        self._push_move_to(p)
        return self^

    def line_to(var self, p: V2) -> Path:
        self._push_line_to(p)
        return self^

    def _push_quad_to(mut self, c: V2, p: V2):
        var a = self._last()
        var n = _curve_segments(dist(a, c) + dist(c, p))
        self._ensure_current()
        ref sub = self.subpaths[len(self.subpaths) - 1]
        for i in range(1, n + 1):
            var t = Float32(i) / Float32(n)
            var u = 1.0 - t
            sub.points.append(V2(
                u * u * a[0] + 2.0 * u * t * c[0] + t * t * p[0],
                u * u * a[1] + 2.0 * u * t * c[1] + t * t * p[1],
            ))

    def _push_cubic_to(mut self, c1: V2, c2: V2, p: V2):
        var a = self._last()
        var n = _curve_segments(dist(a, c1) + dist(c1, c2) + dist(c2, p))
        self._ensure_current()
        ref sub = self.subpaths[len(self.subpaths) - 1]
        for i in range(1, n + 1):
            var t = Float32(i) / Float32(n)
            var u = 1.0 - t
            var b0 = u * u * u
            var b1 = 3.0 * u * u * t
            var b2 = 3.0 * u * t * t
            var b3 = t * t * t
            sub.points.append(V2(
                b0 * a[0] + b1 * c1[0] + b2 * c2[0] + b3 * p[0],
                b0 * a[1] + b1 * c1[1] + b2 * c2[1] + b3 * p[1],
            ))

    def _push_close(mut self):
        if len(self.subpaths) > 0:
            ref sub = self.subpaths[len(self.subpaths) - 1]
            sub.closed = True

    def quad_to(var self, c: V2, p: V2) -> Path:
        self._push_quad_to(c, p)
        return self^

    def cubic_to(var self, c1: V2, c2: V2, p: V2) -> Path:
        self._push_cubic_to(c1, c2, p)
        return self^

    def polygon(var self, var points: List[V2]) -> Path:
        if len(points) < 2:
            return self^
        if len(self.subpaths) > 0:
            var last_idx = len(self.subpaths) - 1
            if len(self.subpaths[last_idx].points) == 1 and not self.subpaths[last_idx].closed:
                _ = self.subpaths.pop()
        var sub = Subpath()
        sub.points = points^
        sub.closed = True
        self.subpaths.append(sub^)
        return self^

    def close(var self) -> Path:
        if len(self.subpaths) > 0:
            ref sub = self.subpaths[len(self.subpaths) - 1]
            sub.closed = True
        return self^

    def bounds(self) -> Optional[V4]:
        var min_x = inf[DType.float32]()
        var min_y = inf[DType.float32]()
        var max_x = -inf[DType.float32]()
        var max_y = -inf[DType.float32]()
        for i in range(len(self.subpaths)):
            ref sub = self.subpaths[i]
            for j in range(len(sub.points)):
                var p = sub.points[j]
                if isfinite(p[0]) and isfinite(p[1]):
                    min_x = min(min_x, p[0])
                    min_y = min(min_y, p[1])
                    max_x = max(max_x, p[0])
                    max_y = max(max_y, p[1])
        if min_x <= max_x and min_y <= max_y:
            return Optional[V4](V4(min_x, min_y, max_x - min_x, max_y - min_y))
        return Optional[V4]()

    def length(self) -> Float32:
        var total = Float64(0.0)
        for i in range(len(self.subpaths)):
            ref sub = self.subpaths[i]
            var count = len(sub.points)
            if count < 2:
                continue
            for j in range(count - 1):
                var seg_len = _dist64(sub.points[j], sub.points[j + 1])
                if isfinite(seg_len) and seg_len > 0.0:
                    total += seg_len
            if sub.closed:
                var seg_len = _dist64(sub.points[count - 1], sub.points[0])
                if isfinite(seg_len) and seg_len > 0.0:
                    total += seg_len
        var out = Float32(total)
        if isfinite(out) and out > 0.0:
            return out
        return 0.0

    def sample_at(self, distance: Float32) -> Optional[PathSample]:
        if not isfinite(distance) or distance < 0.0:
            return Optional[PathSample]()
        var d = Float64(distance)
        var acc = Float64(0.0)
        var hit = Optional[PathSample]()
        var has_last = False
        var last_a = V2(0.0)
        var last_b = V2(0.0)
        var last_len = Float64(0.0)
        for i in range(len(self.subpaths)):
            ref sub = self.subpaths[i]
            var count = len(sub.points)
            if count < 2:
                continue
            for j in range(count):
                if j == count - 1 and not sub.closed:
                    break
                var a = sub.points[j]
                var b = sub.points[j + 1] if j + 1 < count else sub.points[0]
                var seg_len = _dist64(a, b)
                if not isfinite(seg_len) or seg_len <= 0.0:
                    continue
                var end = acc + seg_len
                if not hit and d <= end:
                    var t = Float32(min(max((d - acc) / seg_len, Float64(0.0)), Float64(1.0)))
                    hit = Optional[PathSample](_sample_segment(a, b, seg_len, t))
                last_a = a
                last_b = b
                last_len = seg_len
                has_last = True
                acc = end
        if hit:
            return hit
        var total = Float32(acc)
        if has_last and isfinite(total) and total > 0.0 and distance <= total:
            return Optional[PathSample](_sample_segment(last_a, last_b, last_len, 1.0))
        return Optional[PathSample]()
