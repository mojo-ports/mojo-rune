# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/outline.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outline sink trait, contour emission for TrueType points, bbox/scale adapters, and a path recorder."""
from std.math import isfinite
from rune_font.be import Rect


trait OutlineSink:
    def move_to(mut self, x: Float32, y: Float32):
        ...

    def line_to(mut self, x: Float32, y: Float32):
        ...

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        ...

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        ...

    def close(mut self):
        ...


@fieldwise_init
struct Point(Copyable, ImplicitlyCopyable):
    var x: Float32
    var y: Float32
    var on_curve: Bool


@fieldwise_init
struct GlyphMetrics(Copyable, ImplicitlyCopyable):
    var advance_width: Float32
    var lsb: Float32
    var bbox: Optional[Rect]


comptime CMD_MOVE: UInt8 = 0
comptime CMD_LINE: UInt8 = 1
comptime CMD_QUAD: UInt8 = 2
comptime CMD_CURVE: UInt8 = 3
comptime CMD_CLOSE: UInt8 = 4


struct PathSink(OutlineSink, Copyable):
    """Records outline commands (`cmds`) with their coordinates flattened into `coords`."""
    var cmds: List[UInt8]
    var coords: List[Float32]

    def __init__(out self):
        self.cmds = List[UInt8]()
        self.coords = List[Float32]()

    def move_to(mut self, x: Float32, y: Float32):
        self.cmds.append(CMD_MOVE)
        self.coords.append(x)
        self.coords.append(y)

    def line_to(mut self, x: Float32, y: Float32):
        self.cmds.append(CMD_LINE)
        self.coords.append(x)
        self.coords.append(y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.cmds.append(CMD_QUAD)
        self.coords.append(cx)
        self.coords.append(cy)
        self.coords.append(x)
        self.coords.append(y)

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        self.cmds.append(CMD_CURVE)
        self.coords.append(c1x)
        self.coords.append(c1y)
        self.coords.append(c2x)
        self.coords.append(c2y)
        self.coords.append(x)
        self.coords.append(y)

    def close(mut self):
        self.cmds.append(CMD_CLOSE)

    def clear(mut self):
        self.cmds.clear()
        self.coords.clear()


def include_bbox(mut bbox: Optional[Rect], x: Float32, y: Float32):
    if not isfinite(x) or not isfinite(y):
        return
    if bbox:
        var r = bbox.value()
        if x < r.x_min:
            r.x_min = x
        if y < r.y_min:
            r.y_min = y
        if x > r.x_max:
            r.x_max = x
        if y > r.y_max:
            r.y_max = y
        bbox = Optional[Rect](r)
    else:
        bbox = Optional[Rect](Rect(x, y, x, y))


def points_x_min(points: List[Point], start: Int, end: Int) -> Optional[Float32]:
    var min_x = Optional[Float32]()
    for i in range(start, end):
        var pt = points[i]
        if not isfinite(pt.x) or not isfinite(pt.y):
            continue
        if min_x and min_x.value() <= pt.x:
            continue
        min_x = Optional[Float32](pt.x)
    return min_x


def compute_bbox(points: List[Point]) -> Optional[Rect]:
    var bbox = Optional[Rect]()
    for i in range(len(points)):
        include_bbox(bbox, points[i].x, points[i].y)
    return bbox


def emit_contour[S: OutlineSink](points: List[Point], start: Int, end: Int, mut sink: S):
    """Emits `points[start..=end]` as one closed contour (quadratic splines)."""
    var n = end - start + 1
    if n < 2:
        return
    var start_idx = -1
    for i in range(n):
        if points[start + i].on_curve:
            start_idx = i
            break
    if start_idx < 0:
        var last = points[start + n - 1]
        var first = points[start]
        sink.move_to(0.5 * (last.x + first.x), 0.5 * (last.y + first.y))
        for i in range(n):
            var cur = points[start + i]
            var nxt = points[start + (0 if i + 1 == n else i + 1)]
            sink.quad_to(cur.x, cur.y, 0.5 * (cur.x + nxt.x), 0.5 * (cur.y + nxt.y))
        sink.close()
    else:
        var origin = points[start + start_idx]
        sink.move_to(origin.x, origin.y)
        var has_pending = False
        var pcx: Float32 = 0.0
        var pcy: Float32 = 0.0
        for step in range(1, n):
            var p = points[start + (start_idx + step) % n]
            if p.on_curve:
                if has_pending:
                    sink.quad_to(pcx, pcy, p.x, p.y)
                    has_pending = False
                else:
                    sink.line_to(p.x, p.y)
            else:
                if has_pending:
                    sink.quad_to(pcx, pcy, 0.5 * (pcx + p.x), 0.5 * (pcy + p.y))
                pcx = p.x
                pcy = p.y
                has_pending = True
        if has_pending:
            sink.quad_to(pcx, pcy, origin.x, origin.y)
        sink.close()


def emit_contours[S: OutlineSink](points: List[Point], contour_ends: List[Int], mut sink: S):
    var start = 0
    for i in range(len(contour_ends)):
        var end = contour_ends[i]
        if end < start or end >= len(points):
            return
        emit_contour(points, start, end, sink)
        start = end + 1


def replay_offset[S: OutlineSink](path: PathSink, dx: Float32, dy: Float32, mut sink: S):
    """Re-emits `path` into `sink` with every coordinate shifted (upstream `OffsetSink`)."""
    var ci = 0
    for k in range(len(path.cmds)):
        var c = path.cmds[k]
        if c == CMD_MOVE:
            sink.move_to(path.coords[ci] + dx, path.coords[ci + 1] + dy)
            ci += 2
        elif c == CMD_LINE:
            sink.line_to(path.coords[ci] + dx, path.coords[ci + 1] + dy)
            ci += 2
        elif c == CMD_QUAD:
            sink.quad_to(
                path.coords[ci] + dx, path.coords[ci + 1] + dy, path.coords[ci + 2] + dx, path.coords[ci + 3] + dy
            )
            ci += 4
        elif c == CMD_CURVE:
            sink.curve_to(
                path.coords[ci] + dx,
                path.coords[ci + 1] + dy,
                path.coords[ci + 2] + dx,
                path.coords[ci + 3] + dy,
                path.coords[ci + 4] + dx,
                path.coords[ci + 5] + dy,
            )
            ci += 6
        else:
            sink.close()


def path_bbox(path: PathSink) -> Optional[Rect]:
    """Bounding box over every point incl. control points (upstream `BboxSink`)."""
    var bbox = Optional[Rect]()
    var i = 0
    while i + 1 < len(path.coords):
        include_bbox(bbox, path.coords[i], path.coords[i + 1])
        i += 2
    return bbox


def replay_scaled[S: OutlineSink](path: PathSink, scale: Float32, mut sink: S) -> Bool:
    """Scaled replay (upstream `ScaledSink`); returns True when a coordinate overflowed."""
    var ci = 0
    for k in range(len(path.cmds)):
        var c = path.cmds[k]
        var n = 0
        if c == CMD_MOVE or c == CMD_LINE:
            n = 2
        elif c == CMD_QUAD:
            n = 4
        elif c == CMD_CURVE:
            n = 6
        var v = SIMD[DType.float32, 8](0)
        for j in range(n):
            v[j] = path.coords[ci + j] * scale
            if not isfinite(v[j]):
                return True
        if c == CMD_MOVE:
            sink.move_to(v[0], v[1])
        elif c == CMD_LINE:
            sink.line_to(v[0], v[1])
        elif c == CMD_QUAD:
            sink.quad_to(v[0], v[1], v[2], v[3])
        elif c == CMD_CURVE:
            sink.curve_to(v[0], v[1], v[2], v[3], v[4], v[5])
        else:
            sink.close()
        ci += n
    return False
