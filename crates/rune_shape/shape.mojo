# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# (also the `impl Shape` blocks of gradient.rs, stroke.rs and diagram.rs)
"""`Shape`: a list of strokes and fills painted in order, with `Op` variants, drawn and trimmed
by path length, overlap test, equality, a gradient side arena, builders, and retained bytes.

Deviations from upstream:
- `Op` is one struct with a `kind` tag and the fields each kind uses (Mojo has no enums with
  payloads), so the 48-byte packed `Op` size and the boxed payloads (`RectCornersOp`,
  `StyledStrokeOp`, `TrisOp`) do not exist; `retained_bytes` counts the inline `Op` and its owned
  lists instead.
- Methods that take `self` by value are `var self` builders; `clone()` is `copy()`.
- Pointer identity (`as_ptr`) is not modelled; capacity is.
- `view_box: Option<[f32; 2]>` is `has_view_box` plus `view_box_size`.
"""
from std.math import abs, cos, isfinite, isnan, sin
from std.sys import size_of
from rune_core.color import Color
from rune_shape.path import Path, V2, dist
from rune_shape.stroke_core import FillRule, LineCap, StrokeStyle
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient, F2, F4, rotate_point, rounded_rect_points
from rune_shape.shape_diagram import DiagramPathSpec, PathBudget, PathCommand
from rune_shape.svg_path import path_from_svg

comptime DRAW_RAMP: Float32 = 8.0

comptime OP_STROKE = 0
comptime OP_SEGMENT = 1
comptime OP_HIDDEN = 2
comptime OP_STROKE_STYLED = 3
comptime OP_FILL = 4
comptime OP_FILL_COMPOUND = 5
comptime OP_FILL_AREA = 6
comptime OP_FILL_DIAGRAM = 7
comptime OP_RECT = 8
comptime OP_RECT_CORNERS = 9
comptime OP_TRIS = 10
comptime OP_FILL_GRADIENT = 11
comptime OP_FILL_COMPOUND_GRADIENT = 12
comptime OP_FILL_AREA_GRADIENT = 13
comptime OP_RECT_GRADIENT = 14


def _eq_pts(a: List[F2], b: List[F2]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i][0] != b[i][0] or a[i][1] != b[i][1]:
            return False
    return True


def _eq_contours(a: List[List[F2]], b: List[List[F2]]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not _eq_pts(a[i], b[i]):
            return False
    return True


def _eq_colors(a: List[Color], b: List[Color]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _eq_f4(a: F4, b: F4) -> Bool:
    return a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]


def _push_gradient_into(mut gradients: List[Gradient], var gradient: Gradient) -> Int:
    var idx = len(gradients)
    gradients.append(gradient^)
    return idx


def _sanitize_radii(radii: F4) -> F4:
    var out = F4(0.0)
    for k in range(4):
        var r = radii[k]
        if isfinite(r):
            out[k] = r if r > 0.0 else 0.0
        else:
            out[k] = 0.0
    return out


def _rect_finite(rect: F4) -> Bool:
    return isfinite(rect[0]) and isfinite(rect[1]) and isfinite(rect[2]) and isfinite(rect[3])


def dist_len(pts: List[F2], closed: Bool) -> Float32:
    """Length of a polyline, plus the closing edge when `closed` and it has more than two points."""
    var open_len: Float32 = 0.0
    for i in range(len(pts) - 1):
        open_len = open_len + dist(pts[i], pts[i + 1])
    if closed and len(pts) > 2:
        open_len = open_len + dist(pts[len(pts) - 1], pts[0])
    return open_len


def slice_polyline(points: List[F2], from_d: Float32, to_d: Float32) -> List[F2]:
    """The polyline from `from_d` to `to_d` along its length (from < to)."""
    var out = List[F2]()
    var done: Float32 = 0.0
    for i in range(len(points) - 1):
        var a = points[i]
        var b = points[i + 1]
        var d = dist(a, b)
        if len(out) == 0 and from_d < done + d:
            out.append(_lerp_pt(a, b, from_d - done, d))
        if len(out) > 0:
            if to_d <= done + d:
                out.append(_lerp_pt(a, b, to_d - done, d))
                return out^
            out.append(b)
        done = done + d
    return out^


def _lerp_pt(a: F2, b: F2, at: Float32, d: Float32) -> F2:
    var k: Float32 = 0.0
    if d > 0.0:
        k = _clamp01(at / d)
    return F2(a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k)


def _clamp01(x: Float32) -> Float32:
    if x < 0.0:
        return 0.0
    if x > 1.0:
        return 1.0
    return x


def _fill_fade(total: Float32, done: Float32, at: Float32, t: Float32) -> Float32:
    if total <= 0.0:
        return t
    if done <= 0.0:
        return 1.0
    var ramp = min(DRAW_RAMP, done)
    return _clamp01((at - (done - ramp)) / ramp)


struct Op(Copyable):
    """One stroke, fill, or image operation; `kind` selects which fields are meaningful."""

    var kind: Int
    var points: List[F2]
    var contours: List[List[F2]]
    var closed: Bool
    var width: Float32
    var cap: LineCap
    var color: Color
    var a: F2
    var b: F2
    var anti_alias: Bool
    var rule: FillRule
    var rect: F4
    var radius: Float32
    var radii: F4
    var gradient: Int
    var style: StrokeStyle
    var colors: List[Color]
    var area: Area
    var spec: DiagramPathSpec
    var offset: F2
    var has_budget: Bool
    var budget: PathBudget

    def __init__(out self, kind: Int):
        self.kind = kind
        self.points = List[F2]()
        self.contours = List[List[F2]]()
        self.closed = False
        self.width = 0.0
        self.cap = LineCap.Round
        self.color = Color.TRANSPARENT()
        self.a = F2(0.0)
        self.b = F2(0.0)
        self.anti_alias = True
        self.rule = FillRule.NonZero
        self.rect = F4(0.0)
        self.radius = 0.0
        self.radii = F4(0.0)
        self.gradient = 0
        self.style = StrokeStyle()
        self.colors = List[Color]()
        self.area = Area(FillRule.NonZero)
        self.spec = DiagramPathSpec(List[PathCommand]())
        self.offset = F2(0.0)
        self.has_budget = False
        self.budget = PathBudget.default()

    def __eq__(self, o: Op) -> Bool:
        if self.kind != o.kind:
            return False
        var k = self.kind
        if k == OP_STROKE:
            return (
                _eq_pts(self.points, o.points) and self.closed == o.closed and self.width == o.width
                and self.cap == o.cap and self.color == o.color
            )
        if k == OP_SEGMENT:
            return (
                self.a[0] == o.a[0] and self.a[1] == o.a[1] and self.b[0] == o.b[0] and self.b[1] == o.b[1]
                and self.width == o.width and self.cap == o.cap and self.color == o.color
            )
        if k == OP_HIDDEN:
            return True
        if k == OP_STROKE_STYLED:
            return (
                _eq_pts(self.points, o.points) and self.closed == o.closed and self.width == o.width
                and self.style == o.style and self.color == o.color
            )
        if k == OP_FILL or k == OP_FILL_GRADIENT:
            if k == OP_FILL_GRADIENT:
                return _eq_pts(self.points, o.points) and self.gradient == o.gradient
            return _eq_pts(self.points, o.points) and self.color == o.color and self.anti_alias == o.anti_alias
        if k == OP_FILL_COMPOUND:
            return (
                _eq_contours(self.contours, o.contours) and self.rule == o.rule and self.color == o.color
                and self.anti_alias == o.anti_alias
            )
        if k == OP_FILL_COMPOUND_GRADIENT:
            return _eq_contours(self.contours, o.contours) and self.rule == o.rule and self.gradient == o.gradient
        if k == OP_FILL_AREA:
            return self.area == o.area and self.color == o.color and self.anti_alias == o.anti_alias
        if k == OP_FILL_AREA_GRADIENT:
            return self.area == o.area and self.gradient == o.gradient
        if k == OP_FILL_DIAGRAM:
            return (
                self.spec == o.spec and self.offset[0] == o.offset[0] and self.offset[1] == o.offset[1]
                and self.color == o.color and self.has_budget == o.has_budget
                and (not self.has_budget or self.budget == o.budget)
            )
        if k == OP_RECT:
            return _eq_f4(self.rect, o.rect) and self.radius == o.radius and self.color == o.color
        if k == OP_RECT_CORNERS:
            return _eq_f4(self.rect, o.rect) and _eq_f4(self.radii, o.radii) and self.color == o.color
        if k == OP_RECT_GRADIENT:
            return _eq_f4(self.rect, o.rect) and _eq_f4(self.radii, o.radii) and self.gradient == o.gradient
        if k == OP_TRIS:
            return _eq_pts(self.points, o.points) and _eq_colors(self.colors, o.colors)
        return False


struct Shape(Copyable):
    """A list of strokes and fills, painted in order over the element's fill and under its text."""

    var ops: List[Op]
    var gradients: List[Gradient]
    var has_view_box: Bool
    var view_box_size: F2
    var fixed_arity: Bool

    def __init__(out self):
        self.ops = List[Op]()
        self.gradients = List[Gradient]()
        self.has_view_box = False
        self.view_box_size = F2(0.0)
        self.fixed_arity = False

    def __eq__(self, o: Shape) -> Bool:
        if len(self.ops) != len(o.ops) or len(self.gradients) != len(o.gradients):
            return False
        for i in range(len(self.ops)):
            if not (self.ops[i] == o.ops[i]):
                return False
        for i in range(len(self.gradients)):
            if not (self.gradients[i] == o.gradients[i]):
                return False
        if self.has_view_box != o.has_view_box or self.fixed_arity != o.fixed_arity:
            return False
        return not self.has_view_box or (
            self.view_box_size[0] == o.view_box_size[0] and self.view_box_size[1] == o.view_box_size[1]
        )

    @staticmethod
    def new() -> Shape:
        return Shape()

    @staticmethod
    def with_capacity(cap: Int) -> Shape:
        """An empty shape with room for at least `cap` operations."""
        var s = Shape()
        s.ops.reserve(cap)
        return s^

    def with_fixed_arity(var self) -> Shape:
        self.fixed_arity = True
        return self^

    def clear(mut self):
        """Removes all operations and gradients, resets the view box and fixed arity, keeps capacity."""
        self.ops.clear()
        self.gradients.clear()
        self.has_view_box = False
        self.fixed_arity = False

    def push_gradient(mut self, var gradient: Gradient) -> Int:
        return _push_gradient_into(self.gradients, gradient^)

    def gradient(self, idx: Int) -> Gradient:
        return self.gradients[idx].copy()

    def is_empty(self) -> Bool:
        return len(self.ops) == 0

    # Strokes -----------------------------------------------------------------

    def stroke(var self, var points: List[F2], width: Float32, color: Color) -> Shape:
        """An open polyline through `points`, `width` points wide, with round caps and joints."""
        return self^.stroke_with(points^, False, width, LineCap.Round, color)

    def stroke_with(var self, var points: List[F2], closed: Bool, width: Float32, cap: LineCap, color: Color) -> Shape:
        if len(points) >= 2 and width > 0.0:
            var op = Op(OP_STROKE)
            op.points = points^
            op.closed = closed
            op.width = width
            op.cap = cap
            op.color = color
            self.ops.append(op^)
        return self^

    def line(var self, a: F2, b: F2, width: Float32, cap: LineCap, color: Color) -> Shape:
        var pts = List[F2]()
        pts.append(a)
        pts.append(b)
        return self^.stroke_with(pts^, False, width, cap, color)

    def segment(var self, a: F2, b: F2, width: Float32, cap: LineCap, color: Color) -> Shape:
        """A single straight segment from `a` to `b`."""
        if width > 0.0:
            var op = Op(OP_SEGMENT)
            op.a = a
            op.b = b
            op.width = width
            op.cap = cap
            op.color = color
            self.ops.append(op^)
        return self^

    def hidden(var self) -> Shape:
        """A zero-size placeholder slot that keeps instance arity fixed across frames."""
        self.ops.append(Op(OP_HIDDEN))
        return self^

    def stroke_styled(
        var self, var points: List[F2], closed: Bool, width: Float32, var style: StrokeStyle, color: Color
    ) -> Shape:
        """A polyline stroke with full StrokeStyle control (caps, joins, miter limit, dashes)."""
        if len(points) >= 2 and isfinite(width) and width > 0.0:
            var op = Op(OP_STROKE_STYLED)
            op.points = points^
            op.closed = closed
            op.width = width
            op.style = style^
            op.color = color
            self.ops.append(op^)
        return self^

    def stroke_path_styled(var self, path: Path, width: Float32, style: StrokeStyle, color: Color) -> Shape:
        for i in range(len(path.subpaths)):
            var pts = path.subpaths[i].points.copy()
            self = self^.stroke_styled(pts^, path.subpaths[i].closed, width, style.copy(), color)
        return self^

    def stroke_svg_styled(var self, d: String, width: Float32, style: StrokeStyle, color: Color) -> Shape:
        var path = path_from_svg(d)
        return self^.stroke_path_styled(path, width, style, color)

    def stroke_path(var self, path: Path, width: Float32, cap: LineCap, color: Color) -> Shape:
        """Strokes every subpath of `path`, closed ones back to their start."""
        for i in range(len(path.subpaths)):
            var pts = path.subpaths[i].points.copy()
            self = self^.stroke_with(pts^, path.subpaths[i].closed, width, cap, color)
        return self^

    def stroke_svg(var self, d: String, width: Float32, cap: LineCap, color: Color) -> Shape:
        """Parses SVG path data `d` and strokes every subpath."""
        var path = path_from_svg(d)
        return self^.stroke_path(path, width, cap, color)

    # Fills -------------------------------------------------------------------

    def _push_fill(var self, var points: List[F2], color: Color, anti_alias: Bool) -> Shape:
        if len(points) >= 3:
            var op = Op(OP_FILL)
            op.points = points^
            op.color = color
            op.anti_alias = anti_alias
            self.ops.append(op^)
        return self^

    def _push_fill_path(var self, path: Path, rule: FillRule, color: Color, anti_alias: Bool) -> Shape:
        var contours = List[List[F2]]()
        for i in range(len(path.subpaths)):
            if len(path.subpaths[i].points) >= 3:
                contours.append(path.subpaths[i].points.copy())
        if len(contours) > 0:
            var op = Op(OP_FILL_COMPOUND)
            op.contours = contours^
            op.rule = rule
            op.color = color
            op.anti_alias = anti_alias
            self.ops.append(op^)
        return self^

    def _push_fill_area(var self, area: Area, color: Color, anti_alias: Bool) -> Shape:
        if not area.is_empty():
            var op = Op(OP_FILL_AREA)
            op.area = area.copy()
            op.color = color
            op.anti_alias = anti_alias
            self.ops.append(op^)
        return self^

    def fill(var self, var points: List[F2], color: Color) -> Shape:
        """The inside of the simple polygon through `points` (either winding)."""
        return self^._push_fill(points^, color, True)

    def fill_crisp(var self, var points: List[F2], color: Color) -> Shape:
        """Like `fill`, with hard pixel-center edges (no antialiasing)."""
        return self^._push_fill(points^, color, False)

    def triangles(var self, var points: List[F2], var colors: List[Color]) -> Shape:
        """Ready-made triangles: every three points form one triangle, coloured from `colors`."""
        var count = len(points) // 3
        if count > 0 and len(colors) > 0:
            var pts = List[F2]()
            for i in range(count * 3):
                pts.append(points[i])
            var cols = List[Color]()
            for i in range(min(count, len(colors))):
                cols.append(colors[i])
            var op = Op(OP_TRIS)
            op.points = pts^
            op.colors = cols^
            self.ops.append(op^)
        return self^

    def rect(var self, rect: F4, color: Color) -> Shape:
        """Fills the axis-aligned rectangle `[x, y, width, height]` as one box primitive."""
        return self^.rounded_rect_corners(rect, F4(0.0), color)

    def rounded_rect(var self, rect: F4, radius: Float32, color: Color) -> Shape:
        return self^.rounded_rect_corners(rect, F4(radius), color)

    def rounded_rect_corners(var self, rect: F4, radii: F4, color: Color) -> Shape:
        """Per-corner radii `[top_left, top_right, bottom_right, bottom_left]` in points."""
        if _rect_finite(rect) and rect[2] > 0.0 and rect[3] > 0.0:
            var r = _sanitize_radii(radii)
            if r[0] == r[1] and r[0] == r[2] and r[0] == r[3]:
                var op = Op(OP_RECT)
                op.rect = rect
                op.radius = r[0]
                op.color = color
                self.ops.append(op^)
            else:
                var op = Op(OP_RECT_CORNERS)
                op.rect = rect
                op.radii = r
                op.color = color
                self.ops.append(op^)
        return self^

    def fill_path(var self, path: Path, color: Color) -> Shape:
        return self^._push_fill_path(path, FillRule.NonZero, color, True)

    def fill_path_with(var self, path: Path, rule: FillRule, color: Color) -> Shape:
        return self^._push_fill_path(path, rule, color, True)

    def fill_path_crisp(var self, path: Path, color: Color) -> Shape:
        return self^._push_fill_path(path, FillRule.NonZero, color, False)

    def fill_path_crisp_with(var self, path: Path, rule: FillRule, color: Color) -> Shape:
        return self^._push_fill_path(path, rule, color, False)

    def fill_area(var self, area: Area, color: Color) -> Shape:
        """Fills a pre-triangulated area."""
        return self^._push_fill_area(area, color, True)

    def fill_area_crisp(var self, area: Area, color: Color) -> Shape:
        return self^._push_fill_area(area, color, False)

    def fill_svg(var self, d: String, color: Color) -> Shape:
        var path = path_from_svg(d)
        return self^._push_fill_path(path, FillRule.NonZero, color, True)

    def fill_svg_with(var self, d: String, rule: FillRule, color: Color) -> Shape:
        var path = path_from_svg(d)
        return self^._push_fill_path(path, rule, color, True)

    def fill_svg_crisp(var self, d: String, color: Color) -> Shape:
        var path = path_from_svg(d)
        return self^._push_fill_path(path, FillRule.NonZero, color, False)

    def fill_svg_crisp_with(var self, d: String, rule: FillRule, color: Color) -> Shape:
        var path = path_from_svg(d)
        return self^._push_fill_path(path, rule, color, False)

    def view_box(var self, width: Float32, height: Float32) -> Shape:
        """Coordinates span `width` x `height` and stretch to the element's size."""
        if width > 0.0 and height > 0.0:
            self.has_view_box = True
            self.view_box_size = F2(width, height)
        else:
            self.has_view_box = False
        return self^

    # Gradient fills ----------------------------------------------------------

    def fill_gradient(var self, var points: List[F2], var gradient: Gradient) -> Shape:
        if len(points) >= 3 and not gradient.is_empty():
            var idx = self.push_gradient(gradient^)
            var op = Op(OP_FILL_GRADIENT)
            op.points = points^
            op.gradient = idx
            self.ops.append(op^)
        return self^

    def fill_path_gradient(var self, path: Path, var gradient: Gradient) -> Shape:
        return self^.fill_path_gradient_with(path, FillRule.NonZero, gradient^)

    def fill_path_gradient_with(var self, path: Path, rule: FillRule, var gradient: Gradient) -> Shape:
        if gradient.is_empty():
            return self^
        var contours = List[List[F2]]()
        for i in range(len(path.subpaths)):
            if len(path.subpaths[i].points) >= 3:
                contours.append(path.subpaths[i].points.copy())
        if len(contours) > 0:
            var idx = self.push_gradient(gradient^)
            var op = Op(OP_FILL_COMPOUND_GRADIENT)
            op.contours = contours^
            op.rule = rule
            op.gradient = idx
            self.ops.append(op^)
        return self^

    def fill_area_gradient(var self, area: Area, var gradient: Gradient) -> Shape:
        if not area.is_empty() and not gradient.is_empty():
            var idx = self.push_gradient(gradient^)
            var op = Op(OP_FILL_AREA_GRADIENT)
            op.area = area.copy()
            op.gradient = idx
            self.ops.append(op^)
        return self^

    def fill_svg_gradient(var self, d: String, var gradient: Gradient) -> Shape:
        return self^.fill_svg_gradient_with(d, FillRule.NonZero, gradient^)

    def fill_svg_gradient_with(var self, d: String, rule: FillRule, var gradient: Gradient) -> Shape:
        var path = path_from_svg(d)
        return self^.fill_path_gradient_with(path, rule, gradient^)

    def rect_gradient(var self, rect: F4, var gradient: Gradient) -> Shape:
        return self^.rounded_rect_corners_gradient(rect, F4(0.0), gradient^)

    def rounded_rect_gradient(var self, rect: F4, radius: Float32, var gradient: Gradient) -> Shape:
        return self^.rounded_rect_corners_gradient(rect, F4(radius), gradient^)

    def rounded_rect_corners_gradient(var self, rect: F4, radii: F4, var gradient: Gradient) -> Shape:
        if not gradient.is_empty() and _rect_finite(rect) and rect[2] > 0.0 and rect[3] > 0.0:
            var r = _sanitize_radii(radii)
            var idx = self.push_gradient(gradient^)
            var op = Op(OP_RECT_GRADIENT)
            op.rect = rect
            op.radii = r
            op.gradient = idx
            self.ops.append(op^)
        return self^

    # Diagram paths -----------------------------------------------------------

    def fill_diagram_path(var self, var spec: DiagramPathSpec, color: Color) -> Shape:
        return self^.fill_diagram_path_at(spec^, F2(0.0), color, PathBudget.default())

    def fill_diagram_path_with_budget(var self, var spec: DiagramPathSpec, color: Color, budget: PathBudget) -> Shape:
        return self^.fill_diagram_path_at(spec^, F2(0.0), color, budget)

    def fill_diagram_path_at(var self, var spec: DiagramPathSpec, offset: F2, color: Color, budget: PathBudget) -> Shape:
        if len(spec.commands) > 0:
            var op = Op(OP_FILL_DIAGRAM)
            op.spec = spec^
            op.offset = offset
            op.color = color
            op.has_budget = not (budget == PathBudget.default())
            op.budget = budget
            self.ops.append(op^)
        return self^

    # Queries -----------------------------------------------------------------

    def retained_bytes(self) -> Int:
        """Owned heap bytes: `ops` and `gradients` storage plus per-op buffers (see module notes)."""
        var bytes = self.ops.capacity() * size_of[Op]() + self.gradients.capacity() * size_of[Gradient]()
        for i in range(len(self.gradients)):
            bytes += self.gradients[i].heap_bytes()
        for i in range(len(self.ops)):
            ref op = self.ops[i]
            var k = op.kind
            if k == OP_STROKE or k == OP_STROKE_STYLED or k == OP_FILL or k == OP_FILL_GRADIENT or k == OP_TRIS:
                bytes += op.points.capacity() * 8
                if k == OP_STROKE_STYLED:
                    bytes += op.style.heap_bytes()
                if k == OP_TRIS:
                    bytes += op.colors.capacity() * 16
            elif k == OP_FILL_COMPOUND or k == OP_FILL_COMPOUND_GRADIENT:
                bytes += op.contours.capacity() * size_of[List[F2]]()
                for c in range(len(op.contours)):
                    bytes += op.contours[c].capacity() * 8
            elif k == OP_FILL_AREA or k == OP_FILL_AREA_GRADIENT:
                bytes += op.area.retained_bytes()
            elif k == OP_FILL_DIAGRAM:
                bytes += op.spec.retained_bytes()
                if op.has_budget:
                    bytes += size_of[PathBudget]()
        return bytes

    def overlaps(self) -> Bool:
        """More than one piece drawn, so two can overlap (a multi-segment stroke counts its joints)."""
        var pieces = 0
        for i in range(len(self.ops)):
            ref op = self.ops[i]
            var k = op.kind
            if k == OP_HIDDEN:
                continue
            if k == OP_STROKE:
                if op.closed:
                    pieces += len(op.points)
                else:
                    pieces += len(op.points) - 1
            else:
                pieces += 1
        return pieces > 1

    def drawn(self, t: Float32) -> Shape:
        """This shape drawn on to `t` (0 to 1), as SVG's pathLength trim draws a line."""
        return self.trimmed(0.0, 1.0 if isnan(t) else t)

    def trimmed(self, start: Float32, end: Float32) -> Shape:
        """The part of the strokes from `start` to `end` (0 to 1) of their combined length."""
        var s0: Float32 = 0.0 if isnan(start) else _clamp01(start)
        var t: Float32 = 1.0 if isnan(end) else _clamp01(end)
        if s0 <= 0.0 and t >= 1.0:
            return self.copy()
        var total: Float32 = 0.0
        for i in range(len(self.ops)):
            ref op = self.ops[i]
            if op.kind == OP_STROKE or op.kind == OP_STROKE_STYLED:
                total = total + dist_len(op.points, op.closed)
            elif op.kind == OP_SEGMENT:
                total = total + dist(op.a, op.b)
        var from_d = s0 * total
        var at = t * total
        var done: Float32 = 0.0
        var ops = List[Op]()
        var gradients = List[Gradient]()
        for i in range(len(self.ops)):
            ref op = self.ops[i]
            var k = op.kind
            if k == OP_STROKE or k == OP_STROKE_STYLED:
                var l = dist_len(op.points, op.closed)
                var lo = max(from_d, done)
                var hi = min(at, done + l)
                if lo <= done and hi >= done + l:
                    ops.append(op.copy())
                elif hi > lo:
                    var ring = op.points.copy()
                    if op.closed:
                        ring.append(op.points[0])
                    var cut = slice_polyline(ring, lo - done, hi - done)
                    if len(cut) >= 2:
                        var nop = Op(k)
                        nop.points = cut^
                        nop.closed = False
                        nop.width = op.width
                        nop.color = op.color
                        if k == OP_STROKE:
                            nop.cap = op.cap
                        else:
                            var next_style = op.style.copy()
                            if lo > done:
                                next_style.advance_dash_offset(lo - done)
                            nop.style = next_style^
                        ops.append(nop^)
                done = done + l
            elif k == OP_SEGMENT:
                var l = dist(op.a, op.b)
                var lo = max(from_d, done)
                var hi = min(at, done + l)
                if lo <= done and hi >= done + l:
                    ops.append(op.copy())
                elif hi > lo and l > 0.0:
                    var k0 = _clamp01((lo - done) / l)
                    var k1 = _clamp01((hi - done) / l)
                    var nop = Op(OP_SEGMENT)
                    nop.a = F2(op.a[0] + (op.b[0] - op.a[0]) * k0, op.a[1] + (op.b[1] - op.a[1]) * k0)
                    nop.b = F2(op.a[0] + (op.b[0] - op.a[0]) * k1, op.a[1] + (op.b[1] - op.a[1]) * k1)
                    nop.width = op.width
                    nop.cap = op.cap
                    nop.color = op.color
                    ops.append(nop^)
                done = done + l
            elif k == OP_HIDDEN:
                ops.append(Op(OP_HIDDEN))
            else:
                var fade = _fill_fade(total, done, at, t)
                if fade <= 0.0:
                    continue
                var nop = op.copy()
                if k == OP_FILL or k == OP_FILL_COMPOUND or k == OP_FILL_AREA or k == OP_FILL_DIAGRAM or k == OP_RECT or k == OP_RECT_CORNERS:
                    var c = nop.color
                    c.a = c.a * fade
                    nop.color = c
                elif k == OP_TRIS:
                    for j in range(len(nop.colors)):
                        var c = nop.colors[j]
                        c.a = c.a * fade
                        nop.colors[j] = c
                else:
                    nop.gradient = _push_gradient_into(gradients, self.gradients[op.gradient].with_alpha(fade))
                ops.append(nop^)
        var out = Shape()
        out.ops = ops^
        out.gradients = gradients^
        out.has_view_box = self.has_view_box
        out.view_box_size = self.view_box_size
        out.fixed_arity = self.fixed_arity
        return out^

    def rotated(self, radians: Float32, pivot: F2) -> Shape:
        """A copy turned clockwise by `radians` about `pivot` in shape coordinates."""
        if not isfinite(radians) or abs(radians) <= 1e-6 or not isfinite(pivot[0]) or not isfinite(pivot[1]):
            return self.copy()
        var s = sin(radians)
        var c = cos(radians)
        var gradients = List[Gradient]()
        for i in range(len(self.gradients)):
            gradients.append(self.gradients[i].rotated(radians, pivot))
        var ops = List[Op]()
        for i in range(len(self.ops)):
            ref op = self.ops[i]
            var k = op.kind
            if k == OP_STROKE or k == OP_STROKE_STYLED or k == OP_FILL or k == OP_FILL_GRADIENT or k == OP_TRIS:
                var nop = op.copy()
                nop.points = _rot_all(op.points, pivot, s, c)
                ops.append(nop^)
            elif k == OP_SEGMENT:
                var nop = op.copy()
                nop.a = rotate_point(op.a, pivot, s, c)
                nop.b = rotate_point(op.b, pivot, s, c)
                ops.append(nop^)
            elif k == OP_HIDDEN:
                ops.append(Op(OP_HIDDEN))
            elif k == OP_FILL_COMPOUND or k == OP_FILL_COMPOUND_GRADIENT:
                var nop = op.copy()
                for j in range(len(op.contours)):
                    nop.contours[j] = _rot_all(op.contours[j], pivot, s, c)
                ops.append(nop^)
            elif k == OP_FILL_AREA or k == OP_FILL_AREA_GRADIENT:
                var nop = op.copy()
                nop.area = op.area.rotated(radians, pivot)
                ops.append(nop^)
            elif k == OP_FILL_DIAGRAM:
                var nop = op.copy()
                nop.spec = op.spec.rotated(radians, F2(pivot[0] - op.offset[0], pivot[1] - op.offset[1]))
                ops.append(nop^)
            elif k == OP_RECT:
                var nop = Op(OP_FILL)
                nop.points = _rot_all(rounded_rect_points(op.rect, F4(op.radius)), pivot, s, c)
                nop.color = op.color
                nop.anti_alias = True
                ops.append(nop^)
            elif k == OP_RECT_CORNERS:
                var nop = Op(OP_FILL)
                nop.points = _rot_all(rounded_rect_points(op.rect, op.radii), pivot, s, c)
                nop.color = op.color
                nop.anti_alias = True
                ops.append(nop^)
            elif k == OP_RECT_GRADIENT:
                var nop = Op(OP_FILL_GRADIENT)
                nop.points = _rot_all(rounded_rect_points(op.rect, op.radii), pivot, s, c)
                nop.gradient = op.gradient
                ops.append(nop^)
        var out = Shape()
        out.ops = ops^
        out.gradients = gradients^
        out.has_view_box = self.has_view_box
        out.view_box_size = self.view_box_size
        out.fixed_arity = self.fixed_arity
        return out^


def _rot_all(pts: List[F2], pivot: F2, s: Float32, c: Float32) -> List[F2]:
    var out = List[F2]()
    for i in range(len(pts)):
        out.append(rotate_point(pts[i], pivot, s, c))
    return out^
