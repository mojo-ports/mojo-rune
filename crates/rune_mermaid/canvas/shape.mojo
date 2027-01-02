# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/shape.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flowchart node shapes: the shape tags, their size around a label, their outline and the
boundary point an edge meets (step 152.7, part of the 152.8 merge).

Ported here: `NodeShape` (as `Int` tags with `S_*` constants), `named`, `unlabelled`, `flat`,
`node_size`, `rim`, `boundary`, `outline` and `outline_with_radius`, with their helpers.

Not ported yet: `draw` and the `lid` colour helper, which need `Canvas` (canvas/builder.rs) and
the colour types, so the drawing half of canvas/shape.rs waits for that part.

Deviations: the Rust enum becomes `Int` tags. Rust `f32::MAX` is `Float32.max_finite`. Rust
`f32::min` and `f32::max` are the builtin `min` and `max` here, which do not ignore NaN, so
callers keep their inputs finite.
"""
from std.math import cos, sin, sqrt, pi
from rune_mermaid.canvas.cut import Point
from rune_mermaid.canvas.geometry import arc, ellipse, rounded_rect, to_radians
from rune_mermaid.style import FLOWCHART_RECT_RADIUS

comptime S_RECT: Int = 0
comptime S_ROUND: Int = 1
comptime S_STADIUM: Int = 2
comptime S_SUBROUTINE: Int = 3
comptime S_CYLINDER: Int = 4
comptime S_CIRCLE: Int = 5
comptime S_DOUBLE_CIRCLE: Int = 6
comptime S_ASYMMETRIC: Int = 7
comptime S_DIAMOND: Int = 8
comptime S_HEXAGON: Int = 9
comptime S_LEAN_RIGHT: Int = 10
comptime S_LEAN_LEFT: Int = 11
comptime S_TRAP_BOTTOM: Int = 12
comptime S_TRAP_TOP: Int = 13
comptime S_SMALL_CIRCLE: Int = 14
comptime S_FILLED_CIRCLE: Int = 15
comptime S_FRAMED_CIRCLE: Int = 16
comptime S_CROSSED_CIRCLE: Int = 17
comptime S_BANG: Int = 18
comptime S_CLOUD: Int = 19
comptime S_CARD: Int = 20
comptime S_HOURGLASS: Int = 21
comptime S_BOLT: Int = 22
comptime S_BRACE_LEFT: Int = 23
comptime S_BRACE_RIGHT: Int = 24
comptime S_BRACES: Int = 25
comptime S_DELAY: Int = 26
comptime S_H_CYLINDER: Int = 27
comptime S_LINED_CYLINDER: Int = 28
comptime S_CURVED_TRAPEZOID: Int = 29
comptime S_DIVIDED_RECT: Int = 30
comptime S_DOCUMENT: Int = 31
comptime S_LINED_DOCUMENT: Int = 32
comptime S_DOCUMENTS: Int = 33
comptime S_TAGGED_DOCUMENT: Int = 34
comptime S_TRIANGLE: Int = 35
comptime S_FLIPPED_TRIANGLE: Int = 36
comptime S_FORK: Int = 37
comptime S_WINDOW_PANE: Int = 38
comptime S_LINED_RECT: Int = 39
comptime S_NOTCHED_PENTAGON: Int = 40
comptime S_SLOPED_RECT: Int = 41
comptime S_STACKED_RECT: Int = 42
comptime S_FLAG: Int = 43
comptime S_BOW_RECT: Int = 44
comptime S_TAGGED_RECT: Int = 45
comptime S_TEXT: Int = 46
comptime S_NOTE: Int = 47
comptime NODE_SHAPE_COUNT: Int = 48

comptime PAD_W: Float32 = 28.0
comptime PAD_H: Float32 = 16.0
comptime GLYPH: Float32 = 32.0
"""A glyph drawn over its label is this many points square."""
comptime STACK: Float32 = 5.0
"""How far a stacked shape's back copies sit up and to the right."""
comptime LINED: Float32 = 6.0
"""How far a lined cylinder's second rim sits below its first."""


def _one_of(shape: Int, ids: List[Int]) -> Bool:
    for id in ids:
        if shape == id:
            return True
    return False


def _alias_table() -> List[Tuple[String, Int]]:
    """Every name a Mermaid `@{ shape: ... }` accepts, with its shape tag, in Rust's match order."""
    var t = List[Tuple[String, Int]]()
    var rows = List[Tuple[String, Int]]()
    rows.append(("rect", S_RECT))
    rows.append(("proc", S_RECT))
    rows.append(("process", S_RECT))
    rows.append(("rectangle", S_RECT))
    rows.append(("icon", S_RECT))
    rows.append(("image", S_RECT))
    rows.append(("rounded", S_ROUND))
    rows.append(("event", S_ROUND))
    rows.append(("stadium", S_STADIUM))
    rows.append(("pill", S_STADIUM))
    rows.append(("terminal", S_STADIUM))
    rows.append(("fr-rect", S_SUBROUTINE))
    rows.append(("framed-rectangle", S_SUBROUTINE))
    rows.append(("subproc", S_SUBROUTINE))
    rows.append(("subprocess", S_SUBROUTINE))
    rows.append(("subroutine", S_SUBROUTINE))
    rows.append(("cyl", S_CYLINDER))
    rows.append(("cylinder", S_CYLINDER))
    rows.append(("database", S_CYLINDER))
    rows.append(("db", S_CYLINDER))
    rows.append(("circle", S_CIRCLE))
    rows.append(("circ", S_CIRCLE))
    rows.append(("dbl-circ", S_DOUBLE_CIRCLE))
    rows.append(("double-circle", S_DOUBLE_CIRCLE))
    rows.append(("odd", S_ASYMMETRIC))
    rows.append(("diam", S_DIAMOND))
    rows.append(("decision", S_DIAMOND))
    rows.append(("diamond", S_DIAMOND))
    rows.append(("question", S_DIAMOND))
    rows.append(("hex", S_HEXAGON))
    rows.append(("hexagon", S_HEXAGON))
    rows.append(("prepare", S_HEXAGON))
    rows.append(("lean-r", S_LEAN_RIGHT))
    rows.append(("lean-right", S_LEAN_RIGHT))
    rows.append(("in-out", S_LEAN_RIGHT))
    rows.append(("lean-l", S_LEAN_LEFT))
    rows.append(("lean-left", S_LEAN_LEFT))
    rows.append(("out-in", S_LEAN_LEFT))
    rows.append(("trap-b", S_TRAP_BOTTOM))
    rows.append(("priority", S_TRAP_BOTTOM))
    rows.append(("trapezoid", S_TRAP_BOTTOM))
    rows.append(("trapezoid-bottom", S_TRAP_BOTTOM))
    rows.append(("trap-t", S_TRAP_TOP))
    rows.append(("inv-trapezoid", S_TRAP_TOP))
    rows.append(("manual", S_TRAP_TOP))
    rows.append(("trapezoid-top", S_TRAP_TOP))
    rows.append(("sm-circ", S_SMALL_CIRCLE))
    rows.append(("small-circle", S_SMALL_CIRCLE))
    rows.append(("start", S_SMALL_CIRCLE))
    rows.append(("f-circ", S_FILLED_CIRCLE))
    rows.append(("filled-circle", S_FILLED_CIRCLE))
    rows.append(("junction", S_FILLED_CIRCLE))
    rows.append(("fr-circ", S_FRAMED_CIRCLE))
    rows.append(("framed-circle", S_FRAMED_CIRCLE))
    rows.append(("stop", S_FRAMED_CIRCLE))
    rows.append(("cross-circ", S_CROSSED_CIRCLE))
    rows.append(("crossed-circle", S_CROSSED_CIRCLE))
    rows.append(("summary", S_CROSSED_CIRCLE))
    rows.append(("bang", S_BANG))
    rows.append(("cloud", S_CLOUD))
    rows.append(("notch-rect", S_CARD))
    rows.append(("card", S_CARD))
    rows.append(("notched-rectangle", S_CARD))
    rows.append(("hourglass", S_HOURGLASS))
    rows.append(("collate", S_HOURGLASS))
    rows.append(("bolt", S_BOLT))
    rows.append(("com-link", S_BOLT))
    rows.append(("lightning-bolt", S_BOLT))
    rows.append(("brace", S_BRACE_LEFT))
    rows.append(("brace-l", S_BRACE_LEFT))
    rows.append(("comment", S_BRACE_LEFT))
    rows.append(("brace-r", S_BRACE_RIGHT))
    rows.append(("braces", S_BRACES))
    rows.append(("delay", S_DELAY))
    rows.append(("half-rounded-rectangle", S_DELAY))
    rows.append(("h-cyl", S_H_CYLINDER))
    rows.append(("das", S_H_CYLINDER))
    rows.append(("horizontal-cylinder", S_H_CYLINDER))
    rows.append(("lin-cyl", S_LINED_CYLINDER))
    rows.append(("disk", S_LINED_CYLINDER))
    rows.append(("lined-cylinder", S_LINED_CYLINDER))
    rows.append(("curv-trap", S_CURVED_TRAPEZOID))
    rows.append(("curved-trapezoid", S_CURVED_TRAPEZOID))
    rows.append(("display", S_CURVED_TRAPEZOID))
    rows.append(("div-rect", S_DIVIDED_RECT))
    rows.append(("div-proc", S_DIVIDED_RECT))
    rows.append(("divided-process", S_DIVIDED_RECT))
    rows.append(("divided-rectangle", S_DIVIDED_RECT))
    rows.append(("doc", S_DOCUMENT))
    rows.append(("document", S_DOCUMENT))
    rows.append(("lin-doc", S_LINED_DOCUMENT))
    rows.append(("lined-document", S_LINED_DOCUMENT))
    rows.append(("docs", S_DOCUMENTS))
    rows.append(("documents", S_DOCUMENTS))
    rows.append(("st-doc", S_DOCUMENTS))
    rows.append(("stacked-document", S_DOCUMENTS))
    rows.append(("tag-doc", S_TAGGED_DOCUMENT))
    rows.append(("tagged-document", S_TAGGED_DOCUMENT))
    rows.append(("tri", S_TRIANGLE))
    rows.append(("extract", S_TRIANGLE))
    rows.append(("triangle", S_TRIANGLE))
    rows.append(("flip-tri", S_FLIPPED_TRIANGLE))
    rows.append(("flipped-triangle", S_FLIPPED_TRIANGLE))
    rows.append(("manual-file", S_FLIPPED_TRIANGLE))
    rows.append(("fork", S_FORK))
    rows.append(("join", S_FORK))
    rows.append(("win-pane", S_WINDOW_PANE))
    rows.append(("internal-storage", S_WINDOW_PANE))
    rows.append(("window-pane", S_WINDOW_PANE))
    rows.append(("lin-rect", S_LINED_RECT))
    rows.append(("lin-proc", S_LINED_RECT))
    rows.append(("lined-process", S_LINED_RECT))
    rows.append(("lined-rectangle", S_LINED_RECT))
    rows.append(("shaded-process", S_LINED_RECT))
    rows.append(("notch-pent", S_NOTCHED_PENTAGON))
    rows.append(("loop-limit", S_NOTCHED_PENTAGON))
    rows.append(("notched-pentagon", S_NOTCHED_PENTAGON))
    rows.append(("sl-rect", S_SLOPED_RECT))
    rows.append(("manual-input", S_SLOPED_RECT))
    rows.append(("sloped-rectangle", S_SLOPED_RECT))
    rows.append(("st-rect", S_STACKED_RECT))
    rows.append(("processes", S_STACKED_RECT))
    rows.append(("procs", S_STACKED_RECT))
    rows.append(("stacked-rectangle", S_STACKED_RECT))
    rows.append(("flag", S_FLAG))
    rows.append(("paper-tape", S_FLAG))
    rows.append(("bow-rect", S_BOW_RECT))
    rows.append(("bow-tie-rectangle", S_BOW_RECT))
    rows.append(("stored-data", S_BOW_RECT))
    rows.append(("tag-rect", S_TAGGED_RECT))
    rows.append(("tag-proc", S_TAGGED_RECT))
    rows.append(("tagged-process", S_TAGGED_RECT))
    rows.append(("tagged-rectangle", S_TAGGED_RECT))
    rows.append(("text", S_TEXT))
    return rows^


def named(name: String) -> Optional[Int]:
    """The shape a Mermaid `@{ shape: ... }` name stands for, by short name or alias (`named`)."""
    for row in _alias_table():
        if row[0] == name:
            return row[1]
    return None


def unlabelled(shape: Int) -> Bool:
    """Markers too small to hold their label, which they don't draw."""
    return _one_of(shape, [S_SMALL_CIRCLE, S_FILLED_CIRCLE, S_FRAMED_CIRCLE, S_CROSSED_CIRCLE, S_FORK])


def flat(shape: Int) -> Bool:
    """Shapes whose side facing the next rank is straight, so edges can meet it anywhere along it."""
    return not _one_of(
        shape,
        [
            S_STADIUM, S_CYLINDER, S_CIRCLE, S_DOUBLE_CIRCLE, S_DIAMOND, S_HEXAGON, S_LEAN_RIGHT,
            S_LEAN_LEFT, S_TRAP_BOTTOM, S_TRAP_TOP, S_SMALL_CIRCLE, S_FILLED_CIRCLE, S_FRAMED_CIRCLE,
            S_CROSSED_CIRCLE, S_BANG, S_CLOUD, S_LINED_CYLINDER, S_TRIANGLE, S_FLIPPED_TRIANGLE,
        ],
    )


def rim(w: Float32) -> Float32:
    """How deep a cylinder `w` wide draws its rims: half their height, in Mermaid's proportion."""
    return w / 2.0 / (2.5 + w / 50.0)


def _circle(t: Point, pad: Float32) -> Point:
    var d = max(sqrt(t[0] * t[0] + t[1] * t[1]) + pad, 48.0)
    return Point(d, d)


def node_size(shape: Int, t: Point) -> Point:
    """The size of a node of `shape` around a label measured `t` (node_size)."""
    var w = t[0] + PAD_W
    var h = max(t[1] + PAD_H, 36.0)
    var rect = max(w, 60.0)
    if _one_of(shape, [S_RECT, S_ROUND, S_TAGGED_RECT, S_NOTE]):
        return Point(rect, h)
    if _one_of(shape, [S_STADIUM, S_HEXAGON]):
        return Point(w + h / 2.0, h)
    if _one_of(shape, [S_SUBROUTINE, S_LINED_RECT, S_CARD]):
        return Point(w + 16.0, h)
    if shape == S_ASYMMETRIC:
        return Point(w + h / 3.0, h)
    # The top rim, the body a box would be, and the bottom rim's bulge.
    if shape == S_CYLINDER:
        return Point(rect, h + 3.0 * rim(rect))
    if shape == S_LINED_CYLINDER:
        return Point(rect, h + 3.0 * rim(rect) + LINED)
    if shape == S_H_CYLINDER:
        return Point(w + 24.0, h)
    if _one_of(shape, [S_LEAN_RIGHT, S_LEAN_LEFT, S_TRAP_BOTTOM, S_TRAP_TOP]):
        return Point(w + h * 0.6, h)
    if shape == S_CIRCLE:
        return _circle(t, 20.0)
    if shape == S_DOUBLE_CIRCLE:
        return _circle(t, 30.0)
    if shape == S_DIAMOND:
        var a = t[0] / 2.0 + t[1] + 12.0
        var b = t[1] / 2.0 * a / (t[1] + 12.0) + 10.0
        return Point(2.0 * a, max(2.0 * b, 40.0))
    if _one_of(shape, [S_SMALL_CIRCLE, S_FILLED_CIRCLE]):
        return Point(14.0, 14.0)
    if shape == S_FRAMED_CIRCLE:
        return Point(20.0, 20.0)
    if shape == S_CROSSED_CIRCLE:
        return Point(30.0, 30.0)
    if shape == S_FORK:
        return Point(70.0, 10.0)
    if shape == S_BANG:
        return Point(w * 1.5, h * 1.7)
    if shape == S_CLOUD:
        return Point(w * 1.35, h * 1.55)
    if _one_of(shape, [S_HOURGLASS, S_BOLT]):
        var second = GLYPH + 6.0 + t[1] if t[1] > 0.0 else GLYPH
        return Point(max(t[0], GLYPH), second)
    if _one_of(shape, [S_BRACE_LEFT, S_BRACE_RIGHT]):
        return Point(w + 6.0, h)
    if shape == S_BRACES:
        return Point(w + 18.0, h)
    if _one_of(shape, [S_DELAY, S_CURVED_TRAPEZOID, S_BOW_RECT]):
        return Point(w + h / 2.0, h)
    if shape == S_DIVIDED_RECT:
        return Point(rect, h + 10.0)
    if _one_of(shape, [S_DOCUMENT, S_LINED_DOCUMENT, S_TAGGED_DOCUMENT, S_FLAG, S_SLOPED_RECT]):
        return Point(rect + 8.0, h + 12.0)
    if shape == S_DOCUMENTS:
        return Point(rect + 8.0 + 2.0 * STACK, h + 12.0 + 2.0 * STACK)
    if shape == S_STACKED_RECT:
        return Point(rect + 2.0 * STACK, h + 2.0 * STACK)
    if _one_of(shape, [S_TRIANGLE, S_FLIPPED_TRIANGLE]):
        var tw = 1.6 * (t[0] + 16.0)
        return Point(max(tw, 60.0), max(0.7 * tw, 3.0 * t[1] + 16.0))
    if shape == S_WINDOW_PANE:
        return Point(rect + 10.0, h + 10.0)
    if shape == S_NOTCHED_PENTAGON:
        return Point(w + 24.0, h)
    # S_TEXT
    return Point(t[0] + 12.0, t[1] + 12.0)


def _ray_exit(poly: List[Point], c: Point, d: Point) -> Optional[Float32]:
    """The furthest `t` at which `c + t*d` crosses `poly`."""
    var best: Optional[Float32] = None
    var n = len(poly)
    for i in range(n):
        var p = poly[i]
        var q = poly[(i + 1) % n]
        var e = Point(q[0] - p[0], q[1] - p[1])
        var den = d[0] * e[1] - d[1] * e[0]
        if abs(den) < 1e-9:
            continue
        var w = Point(p[0] - c[0], p[1] - c[1])
        var t = (w[0] * e[1] - w[1] * e[0]) / den
        var u = (w[0] * d[1] - w[1] * d[0]) / den
        if t > 0.0 and u >= 0.0 and u <= 1.0:
            if not best or t > best.value():
                best = t
    return best


def _quad(a: Point, k: Point, b: Point) -> List[Point]:
    """A quadratic Bezier from `a` through control `k` to `b`, as points."""
    var out = List[Point]()
    for i in range(9):
        var t = Float32(i) / 8.0
        var m = 1.0 - t
        out.append(
            Point(
                m * m * a[0] + 2.0 * m * t * k[0] + t * t * b[0],
                m * m * a[1] + 2.0 * m * t * k[1] + t * t * b[1],
            )
        )
    return out^


def _wave(x0: Float32, x1: Float32, y: Float32, amp: Float32) -> List[Point]:
    """A wavy line from `x0` to `x1` around `y`, one and a half periods long."""
    var out = List[Point]()
    var n = 24
    for i in range(n + 1):
        var f = Float32(i) / Float32(n)
        out.append(Point(x0 + (x1 - x0) * f, y + amp * sin(f * 2.0 * pi * 1.5)))
    return out^


def _document(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[Point]:
    """A document's outline: a box whose bottom edge waves."""
    var p = List[Point]()
    p.append(Point(x0, y0))
    p.append(Point(x1, y0))
    p.extend(_wave(x1, x0, y1 - 6.0, 5.0))
    return p^


def _corners(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[Point]:
    return [Point(x0, y0), Point(x1, y0), Point(x1, y1), Point(x0, y1)]


def boundary(shape: Int, c: Point, size: Point, toward: Point) -> Point:
    """Where the line from `c` toward `toward` leaves a node of `shape` and `size` centred at `c`."""
    var dx = toward[0] - c[0]
    var dy = toward[1] - c[1]
    if abs(dx) < 1e-3 and abs(dy) < 1e-3:
        return c
    var a = size[0] / 2.0
    var b = size[1] / 2.0
    var t: Float32
    if _one_of(shape, [S_CIRCLE, S_DOUBLE_CIRCLE, S_SMALL_CIRCLE, S_FILLED_CIRCLE, S_FRAMED_CIRCLE, S_CROSSED_CIRCLE]):
        var ux = dx / a
        var uy = dy / b
        t = 1.0 / sqrt(ux * ux + uy * uy)
    elif shape == S_DIAMOND:
        t = 1.0 / (abs(dx) / a + abs(dy) / b)
    elif _one_of(
        shape,
        [
            S_RECT, S_ROUND, S_SUBROUTINE, S_ASYMMETRIC, S_STADIUM, S_HEXAGON, S_CYLINDER, S_LEAN_RIGHT,
            S_LEAN_LEFT, S_TRAP_BOTTOM, S_TRAP_TOP, S_HOURGLASS, S_BOLT, S_BRACE_LEFT, S_BRACE_RIGHT,
            S_BRACES, S_TEXT,
        ],
    ):
        t = _rect_exit(a, b, dx, dy)
    else:
        var hit = _ray_exit(outline(shape, c, size), c, Point(dx, dy))
        if hit:
            t = hit.value()
        else:
            t = _rect_exit(a, b, dx, dy)
    t = min(t, 1.0)
    return Point(c[0] + dx * t, c[1] + dy * t)


def _rect_exit(a: Float32, b: Float32, dx: Float32, dy: Float32) -> Float32:
    """The ray parameter at which the ray `dx, dy` leaves a box of half-sizes `a, b`."""
    var tx = a / abs(dx) if abs(dx) > 1e-3 else Float32.max_finite
    var ty = b / abs(dy) if abs(dy) > 1e-3 else Float32.max_finite
    return min(tx, ty)


def _bounds(c: Point, s: Point) -> Tuple[Float32, Float32, Float32, Float32]:
    """The box a node takes: (x0, y0, x1, y1)."""
    return (c[0] - s[0] / 2.0, c[1] - s[1] / 2.0, c[0] + s[0] / 2.0, c[1] + s[1] / 2.0)


def outline(shape: Int, c: Point, s: Point) -> List[Point]:
    """A node's outline: the points edges meet and hovering lights up (`outline`)."""
    return outline_with_radius(shape, c, s, FLOWCHART_RECT_RADIUS)


def outline_with_radius(shape: Int, c: Point, s: Point, rect_radius: Float32) -> List[Point]:
    """`outline` with the corner radius of plain rectangles given by the caller."""
    var bx = _bounds(c, s)
    var x0 = bx[0]
    var y0 = bx[1]
    var x1 = bx[2]
    var y1 = bx[3]
    var h = s[1]
    var cy = c[1]
    if shape == S_RECT:
        return rounded_rect(x0, y0, x1, y1, rect_radius)
    if _one_of(shape, [S_SUBROUTINE, S_DIVIDED_RECT, S_LINED_RECT, S_WINDOW_PANE, S_TAGGED_RECT]):
        return rounded_rect(x0, y0, x1, y1, FLOWCHART_RECT_RADIUS)
    if shape == S_ROUND:
        return rounded_rect(x0, y0, x1, y1, 10.0)
    if shape == S_STADIUM:
        return rounded_rect(x0, y0, x1, y1, h / 2.0)
    if _one_of(shape, [S_CIRCLE, S_DOUBLE_CIRCLE, S_SMALL_CIRCLE, S_FILLED_CIRCLE, S_FRAMED_CIRCLE, S_CROSSED_CIRCLE]):
        return ellipse(c, s[0] / 2.0, s[1] / 2.0)
    if shape == S_DIAMOND:
        return [Point(c[0], y0), Point(x1, cy), Point(c[0], y1), Point(x0, cy)]
    if shape == S_HEXAGON:
        var i = h / 4.0
        return [Point(x0 + i, y0), Point(x1 - i, y0), Point(x1, cy), Point(x1 - i, y1), Point(x0 + i, y1), Point(x0, cy)]
    if shape == S_ASYMMETRIC:
        return [Point(x0, y0), Point(x1, y0), Point(x1, y1), Point(x0, y1), Point(x0 + h / 3.0, cy)]
    if shape == S_LEAN_RIGHT:
        return [Point(x0 + h * 0.3, y0), Point(x1, y0), Point(x1 - h * 0.3, y1), Point(x0, y1)]
    if shape == S_LEAN_LEFT:
        return [Point(x0, y0), Point(x1 - h * 0.3, y0), Point(x1, y1), Point(x0 + h * 0.3, y1)]
    if shape == S_TRAP_BOTTOM:
        return [Point(x0 + h * 0.3, y0), Point(x1 - h * 0.3, y0), Point(x1, y1), Point(x0, y1)]
    if shape == S_TRAP_TOP:
        return [Point(x0, y0), Point(x1, y0), Point(x1 - h * 0.3, y1), Point(x0 + h * 0.3, y1)]
    if _one_of(shape, [S_CYLINDER, S_LINED_CYLINDER]):
        var rx = s[0] / 2.0
        var ry = rim(s[0])
        var pts = arc(Point(c[0], y0 + ry), rx, ry, 180.0, 360.0, 20)
        pts.extend(arc(Point(c[0], y1 - ry), rx, ry, 0.0, 180.0, 20))
        return pts^
    if shape == S_H_CYLINDER:
        var rx: Float32 = 8.0
        var ry = h / 2.0
        var pts = arc(Point(x1 - rx, cy), rx, ry, -90.0, 90.0, 20)
        pts.extend(arc(Point(x0 + rx, cy), rx, ry, 90.0, 270.0, 20))
        return pts^
    if shape == S_BANG:
        var out = List[Point]()
        for i in range(28):
            var a = to_radians(Float32(i) * 360.0 / 28.0)
            var r: Float32 = 1.0 if i % 2 == 0 else 0.8
            out.append(Point(c[0] + s[0] / 2.0 * r * cos(a), cy + s[1] / 2.0 * r * sin(a)))
        return out^
    if shape == S_CLOUD:
        var out = List[Point]()
        for i in range(120):
            var a = to_radians(Float32(i) * 3.0)
            var r = 0.84 + 0.16 * sqrt(abs(sin(5.0 * a)))
            out.append(Point(c[0] + s[0] / 2.0 * r * cos(a), cy + s[1] / 2.0 * r * sin(a)))
        return out^
    if shape == S_CARD:
        return [Point(x0 + 12.0, y0), Point(x1, y0), Point(x1, y1), Point(x0, y1), Point(x0, y0 + 12.0)]
    if shape == S_NOTE:
        return [Point(x0, y0), Point(x1 - 10.0, y0), Point(x1, y0 + 10.0), Point(x1, y1), Point(x0, y1)]
    if shape == S_NOTCHED_PENTAGON:
        return [
            Point(x0 + 12.0, y0), Point(x1 - 12.0, y0), Point(x1, y0 + 12.0), Point(x1, y1),
            Point(x0, y1), Point(x0, y0 + 12.0),
        ]
    if shape == S_SLOPED_RECT:
        return [Point(x0, y0 + 12.0), Point(x1, y0), Point(x1, y1), Point(x0, y1)]
    if shape == S_DELAY:
        var p = List[Point]()
        p.append(Point(x0, y0))
        p.extend(arc(Point(x1 - h / 2.0, cy), h / 2.0, h / 2.0, -90.0, 90.0, 16))
        p.append(Point(x0, y1))
        return p^
    if shape == S_CURVED_TRAPEZOID:
        var k = h / 4.0
        var p = List[Point]()
        p.append(Point(x0 + k, y0))
        p.extend(arc(Point(x1 - h / 2.0, cy), h / 2.0, h / 2.0, -90.0, 90.0, 16))
        p.extend(_quad(Point(x0 + k, y1), Point(x0, y1), Point(x0, cy)))
        p.extend(_quad(Point(x0, cy), Point(x0, y0), Point(x0 + k, y0)))
        return p^
    if shape == S_BOW_RECT:
        var rx = h / 4.0
        var p = arc(Point(x1, cy), rx, h / 2.0, 270.0, 90.0, 16)
        p.extend(arc(Point(x0 + rx, cy), rx, h / 2.0, 90.0, 270.0, 16))
        return p^
    if _one_of(shape, [S_DOCUMENT, S_LINED_DOCUMENT, S_TAGGED_DOCUMENT]):
        return _document(x0, y0, x1, y1)
    if shape == S_DOCUMENTS:
        return _document(x0, y0 + 2.0 * STACK, x1 - 2.0 * STACK, y1)
    if shape == S_STACKED_RECT:
        return _corners(x0, y0 + 2.0 * STACK, x1 - 2.0 * STACK, y1)
    if shape == S_FLAG:
        var p = _wave(x0, x1, y0 + 6.0, 5.0)
        p.extend(_wave(x1, x0, y1 - 6.0, 5.0))
        return p^
    if shape == S_TRIANGLE:
        return [Point(c[0], y0), Point(x1, y1), Point(x0, y1)]
    if shape == S_FLIPPED_TRIANGLE:
        return [Point(x0, y0), Point(x1, y0), Point(c[0], y1)]
    if shape == S_FORK:
        return rounded_rect(x0, y0, x1, y1, 2.0)
    # S_HOURGLASS, S_BOLT, S_BRACE_LEFT, S_BRACE_RIGHT, S_BRACES, S_TEXT
    return _corners(x0, y0, x1, y1)
