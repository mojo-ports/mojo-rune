# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/flatten.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tight curve flattening (Wang + bounded De Casteljau) and exact curve extrema bounds.

Deviations: Rust's Option<Transform> is a (use_tf, tf) pair, since Mojo 1.3 has no Option of a
struct without a copy. Rust's `include_cubic` closure `eval` is a function `_cubic_eval`. The
flattened segments are FlatSeg values rather than [f32; 4] arrays, and the De Casteljau stack is
a fixed-size list of 32 entries, as in Rust. This file has no golden of its own; aaa/raster
(step 69.10) exercises it.
"""

from std.math import ceil, sqrt

from rune_svg.geom import CMD_CLOSE, CMD_CURVE_TO, CMD_LINE_TO, CMD_MOVE_TO, CMD_QUAD_TO, Command, Point, Transform
from rune_svg.path_conic import auto_conic_to_quads
from rune_svg.path_data import (
    PathBuf,
    SEG_CLOSE,
    SEG_CONIC,
    SEG_CUBIC,
    SEG_LINE,
    SEG_MOVE,
    SEG_QUAD,
)

comptime FLAT_TOL: Float32 = 0.02
comptime MAX_FLATTENED_SEGMENTS: Int = 262144
comptime MAX_WANG_STEPS: Int = 128
comptime MAX_SUBDIV_DEPTH: Int = 10


struct FlatSeg(Copyable, ImplicitlyCopyable, Movable):
    """One flattened line segment: start (x0, y0) and end (x1, y1)."""

    var x0: Float32
    var y0: Float32
    var x1: Float32
    var y1: Float32

    def __init__(out self, x0: Float32, y0: Float32, x1: Float32, y1: Float32):
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1


struct BoundsAcc(Copyable, ImplicitlyCopyable, Movable):
    """Bounds of the finite points seen, with the curves' true extrema included."""

    var min_x: Float32
    var min_y: Float32
    var max_x: Float32
    var max_y: Float32
    var any: Bool

    def __init__(out self):
        self.min_x = 0.0
        self.min_y = 0.0
        self.max_x = 0.0
        self.max_y = 0.0
        self.any = False

    def include(mut self, p: Point):
        if _finite(p.x) and _finite(p.y):
            if not self.any:
                self.min_x = p.x
                self.max_x = p.x
                self.min_y = p.y
                self.max_y = p.y
            else:
                self.min_x = min(self.min_x, p.x)
                self.max_x = max(self.max_x, p.x)
                self.min_y = min(self.min_y, p.y)
                self.max_y = max(self.max_y, p.y)
            self.any = True

    def include_quad(mut self, p0: Point, p1: Point, p2: Point):
        self.include(p0)
        self.include(p2)
        for axis in range(2):
            var a: Float32
            var b: Float32
            var c: Float32
            if axis == 0:
                a = p0.x
                b = p1.x
                c = p2.x
            else:
                a = p0.y
                b = p1.y
                c = p2.y
            var denom = a - 2.0 * b + c
            if abs(denom) > 1e-12:
                var t = (a - b) / denom
                if t > 0.0 and t < 1.0:
                    var mt = 1.0 - t
                    self.include(
                        Point(
                            mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
                            mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y,
                        )
                    )

    def include_cubic(mut self, p0: Point, p1: Point, p2: Point, p3: Point):
        self.include(p0)
        self.include(p3)
        for axis in range(2):
            var v0: Float32
            var v1: Float32
            var v2: Float32
            var v3: Float32
            if axis == 0:
                v0 = p0.x
                v1 = p1.x
                v2 = p2.x
                v3 = p3.x
            else:
                v0 = p0.y
                v1 = p1.y
                v2 = p2.y
                v3 = p3.y
            var a = Float64(-v0 + 3.0 * v1 - 3.0 * v2 + v3)
            var b = Float64(v0 - 2.0 * v1 + v2)
            var c = Float64(v1 - v0)
            if abs(a) < 1e-12:
                if abs(b) > 1e-12:
                    var t = Float32(-c / (2.0 * b))
                    if t > 0.0 and t < 1.0:
                        self.include(_cubic_eval(p0, p1, p2, p3, t))
            else:
                var disc = b * b - a * c
                if disc >= 0.0:
                    var s = sqrt(disc)
                    var r0 = Float32((-b - s) / a)
                    var r1 = Float32((-b + s) / a)
                    if r0 > 0.0 and r0 < 1.0:
                        self.include(_cubic_eval(p0, p1, p2, p3, r0))
                    if r1 > 0.0 and r1 < 1.0:
                        self.include(_cubic_eval(p0, p1, p2, p3, r1))

    def include_segments(mut self, segs: List[FlatSeg]):
        for i in range(len(segs)):
            self.include(Point(segs[i].x0, segs[i].y0))
            self.include(Point(segs[i].x1, segs[i].y1))

    def finish(self) -> Optional[Tuple[Float32, Float32, Float32, Float32]]:
        if not self.any:
            return None
        return Optional((self.min_x, self.min_y, self.max_x, self.max_y))


def _finite(v: Float32) -> Bool:
    return v == v and v - v == 0.0


def _same(a: Point, b: Point) -> Bool:
    return a.x == b.x and a.y == b.y


def _cubic_eval(p0: Point, p1: Point, p2: Point, p3: Point, t: Float32) -> Point:
    var mt = 1.0 - t
    var mt2 = mt * mt
    var t2 = t * t
    return Point(
        mt2 * mt * p0.x + 3.0 * mt2 * t * p1.x + 3.0 * mt * t2 * p2.x + t2 * t * p3.x,
        mt2 * mt * p0.y + 3.0 * mt2 * t * p1.y + 3.0 * mt * t2 * p2.y + t2 * t * p3.y,
    )


def _map_pt(p: Point, use_tf: Bool, tf: Transform) -> Point:
    if use_tf:
        return tf.transform_point(p)
    return p


def _push_line(p0: Point, p1: Point, mut out: List[FlatSeg]) -> Bool:
    """Appends the line when it is finite and not horizontal. False when out is full."""
    if not (_finite(p0.x) and _finite(p0.y) and _finite(p1.x) and _finite(p1.y)):
        return True
    if p0.y != p1.y:
        if len(out) >= MAX_FLATTENED_SEGMENTS:
            return False
        out.append(FlatSeg(p0.x, p0.y, p1.x, p1.y))
    return True


def flatten_commands(
    cmds: List[Command],
    use_tf: Bool,
    tf: Transform,
    mut out: List[FlatSeg],
    mut bounds: BoundsAcc,
) -> Bool:
    var start = _map_pt(Point.zero(), use_tf, tf)
    var cur = start
    var is_open = False
    for k in range(len(cmds)):
        var cmd = cmds[k]
        if cmd.kind == CMD_MOVE_TO:
            if is_open and not _same(cur, start) and not _push_line(cur, start, out):
                return False
            var p = _map_pt(cmd.p0, use_tf, tf)
            start = p
            cur = p
            is_open = True
        elif cmd.kind == CMD_LINE_TO:
            var p = _map_pt(cmd.p0, use_tf, tf)
            is_open = True
            bounds.include(cur)
            bounds.include(p)
            if not _push_line(cur, p, out):
                return False
            cur = p
        elif cmd.kind == CMD_QUAD_TO:
            var c = _map_pt(cmd.p0, use_tf, tf)
            var p = _map_pt(cmd.p1, use_tf, tf)
            is_open = True
            bounds.include_quad(cur, c, p)
            if not _flatten_quad(cur, c, p, out):
                return False
            cur = p
        elif cmd.kind == CMD_CURVE_TO:
            var c1 = _map_pt(cmd.p0, use_tf, tf)
            var c2 = _map_pt(cmd.p1, use_tf, tf)
            var p = _map_pt(cmd.p2, use_tf, tf)
            is_open = True
            bounds.include_cubic(cur, c1, c2, p)
            if not _flatten_cubic(cur, c1, c2, p, out):
                return False
            cur = p
        elif cmd.kind == CMD_CLOSE:
            if is_open and not _same(cur, start) and not _push_line(cur, start, out):
                return False
            cur = start
            is_open = False
    if is_open and not _same(cur, start) and not _push_line(cur, start, out):
        return False
    return True


def flatten_path_buf(
    path: PathBuf,
    use_tf: Bool,
    tf: Transform,
    mut out: List[FlatSeg],
    mut bounds: BoundsAcc,
) -> Bool:
    var start = _map_pt(Point.zero(), use_tf, tf)
    var cur = start
    var is_open = False
    var it = path.segments()
    while True:
        var seg_opt = it.next()
        if not seg_opt:
            break
        var seg = seg_opt.value()
        if seg.kind == SEG_MOVE:
            if is_open and not _same(cur, start) and not _push_line(cur, start, out):
                return False
            var p = _map_pt(seg.p0, use_tf, tf)
            start = p
            cur = p
            is_open = True
        elif seg.kind == SEG_LINE:
            var p = _map_pt(seg.p0, use_tf, tf)
            is_open = True
            bounds.include(cur)
            bounds.include(p)
            if not _push_line(cur, p, out):
                return False
            cur = p
        elif seg.kind == SEG_QUAD:
            var c = _map_pt(seg.p0, use_tf, tf)
            var p = _map_pt(seg.p1, use_tf, tf)
            is_open = True
            bounds.include_quad(cur, c, p)
            if not _flatten_quad(cur, c, p, out):
                return False
            cur = p
        elif seg.kind == SEG_CUBIC:
            var c1 = _map_pt(seg.p0, use_tf, tf)
            var c2 = _map_pt(seg.p1, use_tf, tf)
            var p = _map_pt(seg.p2, use_tf, tf)
            is_open = True
            bounds.include_cubic(cur, c1, c2, p)
            if not _flatten_cubic(cur, c1, c2, p, out):
                return False
            cur = p
        elif seg.kind == SEG_CONIC:
            var c = _map_pt(seg.p0, use_tf, tf)
            var p = _map_pt(seg.p1, use_tf, tf)
            is_open = True
            var quads_opt = auto_conic_to_quads(cur, c, p, seg.weight, 0.25)
            if quads_opt:
                var quads = quads_opt.value().copy()
                var idx = 1
                var prev = cur
                for _ in range(quads.len):
                    var qc = quads.points[idx]
                    var qp = quads.points[idx + 1]
                    bounds.include_quad(prev, qc, qp)
                    if not _flatten_quad(prev, qc, qp, out):
                        return False
                    prev = qp
                    idx += 2
                cur = p
            else:
                bounds.include_quad(cur, c, p)
                if not _flatten_quad(cur, c, p, out):
                    return False
                cur = p
        elif seg.kind == SEG_CLOSE:
            if is_open and not _same(cur, start) and not _push_line(cur, start, out):
                return False
            cur = start
            is_open = False
    if is_open and not _same(cur, start) and not _push_line(cur, start, out):
        return False
    return True


struct _QuadItem(Copyable, ImplicitlyCopyable, Movable):
    var a: Point
    var b: Point
    var c: Point
    var depth: Int

    def __init__(out self, a: Point, b: Point, c: Point, depth: Int):
        self.a = a
        self.b = b
        self.c = c
        self.depth = depth


def _flatten_quad(p0: Point, p1: Point, p2: Point, mut out: List[FlatSeg]) -> Bool:
    if not (
        _finite(p0.x)
        and _finite(p0.y)
        and _finite(p1.x)
        and _finite(p1.y)
        and _finite(p2.x)
        and _finite(p2.y)
    ):
        return True
    var dx = p0.x - 2.0 * p1.x + p2.x
    var dy = p0.y - 2.0 * p1.y + p2.y
    var err_sq = dx * dx + dy * dy
    var thresh = 4.0 * FLAT_TOL
    if err_sq <= thresh * thresh:
        return _push_line(p0, p2, out)
    var n_f = ceil(sqrt(sqrt(err_sq) / thresh))
    if n_f <= Float32(MAX_WANG_STEPS):
        var n = max(Int(n_f), 2)
        var inv = 1.0 / Float32(n)
        var prev = p0
        for i in range(1, n):
            var t = Float32(i) * inv
            var mt = 1.0 - t
            var q = Point(
                mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
                mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y,
            )
            if not _push_line(prev, q, out):
                return False
            prev = q
        return _push_line(prev, p2, out)

    var stack = List[_QuadItem]()
    for _ in range(32):
        stack.append(_QuadItem(Point.zero(), Point.zero(), Point.zero(), 0))
    var sp = 1
    stack[0] = _QuadItem(p0, p1, p2, 0)
    while sp > 0:
        sp -= 1
        var item = stack[sp]
        var a = item.a
        var b = item.b
        var c = item.c
        var depth = item.depth
        var ddx = a.x - 2.0 * b.x + c.x
        var ddy = a.y - 2.0 * b.y + c.y
        if depth >= MAX_SUBDIV_DEPTH or ddx * ddx + ddy * ddy <= thresh * thresh or sp + 2 > len(stack):
            if not _push_line(a, c, out):
                return False
            continue
        var ab = Point((a.x + b.x) * 0.5, (a.y + b.y) * 0.5)
        var bc = Point((b.x + c.x) * 0.5, (b.y + c.y) * 0.5)
        var mid = Point((ab.x + bc.x) * 0.5, (ab.y + bc.y) * 0.5)
        stack[sp] = _QuadItem(mid, bc, c, depth + 1)
        stack[sp + 1] = _QuadItem(a, ab, mid, depth + 1)
        sp += 2
    return True


struct _CubicItem(Copyable, ImplicitlyCopyable, Movable):
    var a: Point
    var b: Point
    var c: Point
    var d: Point
    var depth: Int

    def __init__(out self, a: Point, b: Point, c: Point, d: Point, depth: Int):
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.depth = depth


def _flatten_cubic(p0: Point, p1: Point, p2: Point, p3: Point, mut out: List[FlatSeg]) -> Bool:
    if not (
        _finite(p0.x)
        and _finite(p0.y)
        and _finite(p1.x)
        and _finite(p1.y)
        and _finite(p2.x)
        and _finite(p2.y)
        and _finite(p3.x)
        and _finite(p3.y)
    ):
        return True
    var d1x = p0.x - 2.0 * p1.x + p2.x
    var d1y = p0.y - 2.0 * p1.y + p2.y
    var d2x = p1.x - 2.0 * p2.x + p3.x
    var d2y = p1.y - 2.0 * p2.y + p3.y
    var max_sq = max(d1x * d1x + d1y * d1y, d2x * d2x + d2y * d2y)
    var thresh = FLAT_TOL / 0.75
    if max_sq <= thresh * thresh:
        return _push_line(p0, p3, out)
    var n_f = ceil(sqrt(sqrt(max_sq) / thresh))
    if n_f <= Float32(MAX_WANG_STEPS):
        var n = max(Int(n_f), 2)
        var inv = 1.0 / Float32(n)
        var prev = p0
        for i in range(1, n):
            var t = Float32(i) * inv
            var q = _cubic_eval(p0, p1, p2, p3, t)
            if not _push_line(prev, q, out):
                return False
            prev = q
        return _push_line(prev, p3, out)

    var stack = List[_CubicItem]()
    for _ in range(32):
        stack.append(_CubicItem(Point.zero(), Point.zero(), Point.zero(), Point.zero(), 0))
    var sp = 1
    stack[0] = _CubicItem(p0, p1, p2, p3, 0)
    while sp > 0:
        sp -= 1
        var item = stack[sp]
        var a = item.a
        var b = item.b
        var c = item.c
        var d = item.d
        var depth = item.depth
        var x1 = a.x - 2.0 * b.x + c.x
        var y1 = a.y - 2.0 * b.y + c.y
        var x2 = b.x - 2.0 * c.x + d.x
        var y2 = b.y - 2.0 * c.y + d.y
        var msq = max(x1 * x1 + y1 * y1, x2 * x2 + y2 * y2)
        if depth >= MAX_SUBDIV_DEPTH or msq <= thresh * thresh or sp + 2 > len(stack):
            if not _push_line(a, d, out):
                return False
            continue
        var ab = Point((a.x + b.x) * 0.5, (a.y + b.y) * 0.5)
        var bc = Point((b.x + c.x) * 0.5, (b.y + c.y) * 0.5)
        var cd = Point((c.x + d.x) * 0.5, (c.y + d.y) * 0.5)
        var abc = Point((ab.x + bc.x) * 0.5, (ab.y + bc.y) * 0.5)
        var bcd = Point((bc.x + cd.x) * 0.5, (bc.y + cd.y) * 0.5)
        var mid = Point((abc.x + bcd.x) * 0.5, (abc.y + bcd.y) * 0.5)
        stack[sp] = _CubicItem(mid, bcd, cd, d, depth + 1)
        stack[sp + 1] = _CubicItem(a, ab, abc, mid, depth + 1)
        sp += 2
    return True
