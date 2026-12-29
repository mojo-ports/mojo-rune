# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/sink/shape_sink.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of `sink/shape_sink.rs`: `ShapeSink`, the `VectorSink` implementor that lowers evaluated
primitives onto `rune_shape` `Shape` ops, and `rounded_rect_points_into`.

Deviations: `ShapeSink` owns its `Shape` by value (take it back with `finish()`) instead of holding
`&mut Shape`; its scratch is a plain `SinkScratch` value (no thread-local pool). `stroke_path_styled`
is an inherent method; `ShapeSink` conforms to `StyledStrokeSink` (item/emit.mojo), which is where the styled
variant lives, so `evaluate_shape` accepts it.

Deferred (one reason each):
- Scratch pool identity, rest/trim hook and epoch checks (`sink_scratch_lifecycle_*`,
  `sink_scratch_reentrancy_*`): the thread-local pool and hooks are not ported.
- `sink_scratch_discards_on_unwind`: Mojo 1.3 has no unwinding.
- `sink_scratch_isolated_across_threads`: Mojo 1.3 has no threads.
- The scene block of `shape_sink_parity_and_100_consecutive_frames` (`VectorScene.sample_into`):
  the scene sampling entry point is not ported yet (78.4).
"""
from std.math import ceil, isfinite, sqrt

from rune_core.color import Color
from rune_shape.path import Path, V2
from rune_shape.shape import (
    OP_FILL, OP_FILL_AREA, OP_FILL_AREA_GRADIENT, OP_FILL_COMPOUND, OP_FILL_COMPOUND_GRADIENT,
    OP_FILL_GRADIENT, OP_RECT, OP_RECT_CORNERS, OP_RECT_GRADIENT, OP_STROKE, OP_STROKE_STYLED,
    Op, Shape,
)
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient, InlineArrayF6
from rune_shape.stroke_core import FillRule, LineCap, LineJoin, StrokeStyle
from rune_vector.clip import extract_convex_clip_into
from rune_vector.lottie.shapes.rect_points import rounded_rect_points_libm
from rune_vector.item.emit import StyledStrokeSink
from rune_vector.sink.mod import (
    ALPHA_EPS, CollectedContours, ResolvedPaint, VectorMatteMode, VectorSink,
    clamp_alpha, clip_polygon_with, clip_polyline_runs, is_strictly_convex_simple, transform_points,
)
from rune_vector.sink.scratch import SinkScratch, recycle_ring
from rune_vector.transform import Affine2, libm_sin_cos

comptime ROUNDED_RECT_TOLERANCE: Float32 = 0.1
comptime PI_F32: Float32 = 3.141592653589793
comptime FRAC_PI_2_F32: Float32 = 1.5707963267948966
comptime TAU_F32: Float32 = 6.283185307179586
comptime P2F32 = SIMD[DType.float32, 2]


def rounded_rect_points_into(
    rect: SIMD[DType.float32, 4],
    radii: SIMD[DType.float32, 4],
    mut out: List[SIMD[DType.float32, 2]],
):
    """Fills `out` with the same vertices as `rune_shape.rounded_rect_points` (pooled capacity)."""
    out.clear()
    var x = rect[0]
    var y = rect[1]
    var w = rect[2]
    var h = rect[3]
    if not (w > 0.0 and h > 0.0 and isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h)):
        return

    var r = SIMD[DType.float32, 4](0.0)
    for i in range(4):
        r[i] = max(radii[i], 0.0) if isfinite(radii[i]) else 0.0

    var f: Float32 = 1.0
    if r[0] + r[1] > w:
        f = min(f, w / (r[0] + r[1]))
    if r[2] + r[3] > w:
        f = min(f, w / (r[2] + r[3]))
    if r[0] + r[3] > h:
        f = min(f, h / (r[0] + r[3]))
    if r[1] + r[2] > h:
        f = min(f, h / (r[1] + r[2]))
    r = r * f

    if r[0] == 0.0 and r[1] == 0.0 and r[2] == 0.0 and r[3] == 0.0:
        out.append(P2F32(x, y))
        out.append(P2F32(x + w, y))
        out.append(P2F32(x + w, y + h))
        out.append(P2F32(x, y + h))
        return

    # Corner order matches the Rust source: top-left, top-right, bottom-right, bottom-left.
    var cxs = SIMD[DType.float32, 4](x + r[0], x + w - r[1], x + w - r[2], x + r[3])
    var cys = SIMD[DType.float32, 4](y + r[0], y + r[1], y + h - r[2], y + h - r[3])
    var a0s = SIMD[DType.float32, 4](PI_F32, 1.5 * PI_F32, 0.0, FRAC_PI_2_F32)
    var a1s = SIMD[DType.float32, 4](1.5 * PI_F32, TAU_F32, FRAC_PI_2_F32, PI_F32)

    for k in range(4):
        var c = P2F32(cxs[k], cys[k])
        var rad = r[k]
        if rad <= 1e-4:
            out.append(c)
            continue
        var arc_len = rad * FRAC_PI_2_F32
        var steps_f = ceil(sqrt(arc_len / ROUNDED_RECT_TOLERANCE) * 0.5)
        steps_f = min(max(steps_f, 2.0), 64.0)
        var steps = Int(steps_f)
        var a0 = a0s[k]
        var a1 = a1s[k]
        for step in range(steps + 1):
            var a = a0 + (a1 - a0) * (Float32(step) / Float32(steps))
            var sc = libm_sin_cos(a)
            var p = P2F32(c[0] + rad * sc[1], c[1] + rad * sc[0])
            if len(out) == 0:
                out.append(p)
            else:
                var prev = out[len(out) - 1]
                var dx = prev[0] - p[0]
                var dy = prev[1] - p[1]
                if sqrt(dx * dx + dy * dy) > 1e-4:
                    out.append(p)

    if len(out) > 2:
        var dx = out[0][0] - out[len(out) - 1][0]
        var dy = out[0][1] - out[len(out) - 1][1]
        if sqrt(dx * dx + dy * dy) <= 1e-4:
            _ = out.pop()


def _xf(world: Affine2) -> Optional[Affine2]:
    """`world` as an optional transform: `None` when it is the identity."""
    if world.is_identity():
        return None
    return Optional[Affine2](world)


struct ShapeSink(StyledStrokeSink, VectorSink, Movable):
    """Lowers evaluated vector primitives onto Rune's `Shape` ops (`ShapeSink` in `sink/shape_sink.rs`)."""

    var out: Shape
    var apply_view_box: Bool
    var scratch: SinkScratch

    def __init__(out self, var out: Shape, apply_view_box: Bool = True):
        self.out = out^
        self.apply_view_box = apply_view_box
        self.scratch = SinkScratch()

    def finish(var self) -> Shape:
        """Gives back the populated `Shape`."""
        return self.out.copy()

    def shape(self) -> Shape:
        return self.out.copy()

    def has_active_clip(self) -> Bool:
        for i in range(len(self.scratch.clips)):
            if self.scratch.clips[i]:
                return True
        return False

    def clip_polygon(mut self, points: List[V2], transform: Optional[Affine2]) -> Optional[List[V2]]:
        return clip_polygon_with(
            self.scratch.clips, points, transform, self.scratch.clip_a, self.scratch.clip_b
        )

    def emit_simple_fill(mut self, var points: List[V2], anti_alias: Bool, var paint: ResolvedPaint, world: Affine2):
        if paint.is_gradient:
            var transformed = paint.gradient.transformed(InlineArrayF6(world.m))
            if not transformed.is_empty():
                var idx = self.out.push_gradient(transformed^)
                var op = Op(OP_FILL_GRADIENT)
                op.points = points^
                op.gradient = idx
                self.out.ops.append(op^)
        else:
            var op = Op(OP_FILL)
            op.points = points^
            op.color = paint.color
            op.anti_alias = anti_alias
            self.out.ops.append(op^)

    def emit_contours(
        mut self,
        var contours: CollectedContours,
        rule: FillRule,
        anti_alias: Bool,
        var paint: ResolvedPaint,
        world: Affine2,
    ):
        var count = len(contours)
        if count == 0:
            return
        if count == 1 and paint.is_gradient and rule == FillRule.NonZero and is_strictly_convex_simple(contours[0]):
            var single = contours[0].copy()
            self.emit_simple_fill(single^, anti_alias, paint^, world)
            return
        if paint.is_gradient:
            var transformed = paint.gradient.transformed(InlineArrayF6(world.m))
            if not transformed.is_empty():
                var idx = self.out.push_gradient(transformed^)
                var op = Op(OP_FILL_COMPOUND_GRADIENT)
                op.contours = contours^
                op.rule = rule
                op.gradient = idx
                self.out.ops.append(op^)
        else:
            var op = Op(OP_FILL_COMPOUND)
            op.contours = contours^
            op.rule = rule
            op.color = paint.color
            op.anti_alias = anti_alias
            self.out.ops.append(op^)

    def stroke_path_styled(
        mut self,
        path: Path,
        width: Float32,
        style: StrokeStyle,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        var needs_styled = style.cap == LineCap.Square or style.join != LineJoin.Round or style.is_dashed()
        if not needs_styled:
            self.stroke_path(path, width, style.cap, color, scale_width, world_transform, opacity)
            return
        var op_opacity = clamp_alpha(opacity)
        if op_opacity <= ALPHA_EPS or not world_transform.is_finite() or not isfinite(width) or width <= 0.0:
            return
        var eff_alpha = clamp_alpha(color.a) * op_opacity
        if eff_alpha <= ALPHA_EPS:
            return
        var scale: Float32 = world_transform.stroke_scale() if scale_width else 1.0
        var eff_width = width * scale
        if not isfinite(eff_width) or eff_width <= 0.0:
            return
        var eff_color = color
        eff_color.a = eff_alpha
        var scaled_style = StrokeStyle()
        scaled_style.cap = style.cap
        scaled_style.join = style.join
        scaled_style.miter_limit = style.miter_limit
        if style.is_dashed():
            var dashes = List[Float32]()
            for i in range(len(style.dash_array)):
                dashes.append(style.dash_array[i] * scale)
            scaled_style.dash_array = dashes^
            scaled_style.dash_offset = style.dash_offset * scale
        var transform = _xf(world_transform)
        var clipped = self.has_active_clip()
        for s in range(len(path.subpaths)):
            if len(path.subpaths[s].points) < 2:
                continue
            var sub_points = path.subpaths[s].points.copy()
            var sub_closed = path.subpaths[s].closed
            if clipped:
                var runs = clip_polyline_runs(self.scratch.clips, sub_points, sub_closed, transform)
                for r in range(len(runs)):
                    var op = Op(OP_STROKE_STYLED)
                    op.points = runs[r].copy()
                    op.closed = False
                    op.width = eff_width
                    op.style = scaled_style.copy()
                    op.color = eff_color
                    self.out.ops.append(op^)
            else:
                var op = Op(OP_STROKE_STYLED)
                op.points = transform_points(sub_points, transform)
                op.closed = sub_closed
                op.width = eff_width
                op.style = scaled_style.copy()
                op.color = eff_color
                self.out.ops.append(op^)

    def begin_scene(mut self, view_box: V2):
        if (
            self.apply_view_box
            and isfinite(view_box[0])
            and isfinite(view_box[1])
            and view_box[0] > 0.0
            and view_box[1] > 0.0
        ):
            self.out.has_view_box = True
            self.out.view_box_size = view_box

    def begin_group(mut self, world_transform: Affine2, opacity: Float32):
        pass

    def end_group(mut self):
        pass

    def push_clip(mut self, path: Path, rule: FillRule, world_transform: Affine2):
        var ring = extract_convex_clip_into(path, world_transform, self.scratch.spare_rings)
        self.scratch.clips.append(ring^)

    def pop_clip(mut self):
        if len(self.scratch.clips) == 0:
            return
        var top = self.scratch.clips.pop()
        if top:
            recycle_ring(top.value().copy(), self.scratch.spare_rings)

    def push_matte(mut self, mode: VectorMatteMode, path: Path, rule: FillRule, world_transform: Affine2):
        var ring: Optional[List[V2]] = None
        if mode == VectorMatteMode.ALPHA:
            ring = extract_convex_clip_into(path, world_transform, self.scratch.spare_rings)
        self.scratch.clips.append(ring^)

    def pop_matte(mut self):
        self.pop_clip()

    def fill_path(
        mut self,
        path: Path,
        rule: FillRule,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        var p = paint.copy()
        var op_opacity = clamp_alpha(opacity)
        if op_opacity <= ALPHA_EPS or not world_transform.is_finite():
            return
        p = p.with_opacity(op_opacity)
        if p.is_invisible():
            return
        var transform = _xf(world_transform)
        var clipped = self.has_active_clip()
        var contours = CollectedContours()
        for s in range(len(path.subpaths)):
            if len(path.subpaths[s].points) < 3:
                continue
            var sub_points = path.subpaths[s].points.copy()
            if clipped:
                var clipped_pts = self.clip_polygon(sub_points, transform)
                if not clipped_pts:
                    continue
                contours.append(clipped_pts.value().copy())
            else:
                contours.append(transform_points(sub_points, transform))
        self.emit_contours(contours^, rule, anti_alias, p^, world_transform)

    def fill_area(
        mut self,
        area: Area,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        var p = paint.copy()
        var op_opacity = clamp_alpha(opacity)
        if area.is_empty() or op_opacity <= ALPHA_EPS or not world_transform.is_finite():
            return
        if (
            area.has_rect
            and not self.has_active_clip()
            and anti_alias
            and world_transform.is_axis_aligned_positive()
        ):
            self.fill_rect(area.rect, area.radii, anti_alias, p, world_transform, op_opacity)
            return
        p = p.with_opacity(op_opacity)
        if p.is_invisible():
            return
        if self.has_active_clip():
            var transform = _xf(world_transform)
            var contours = CollectedContours()
            for c in range(area.contour_count()):
                var clipped_pts = self.clip_polygon(area.contour(c), transform)
                if clipped_pts:
                    contours.append(clipped_pts.value().copy())
            self.emit_contours(contours^, area.rule, anti_alias, p^, world_transform)
            return
        var transformed_area = area.transformed(InlineArrayF6(world_transform.m))
        if transformed_area.is_empty():
            return
        if p.is_gradient:
            var transformed_grad = p.gradient.transformed(InlineArrayF6(world_transform.m))
            if not transformed_grad.is_empty():
                var idx = self.out.push_gradient(transformed_grad^)
                var op = Op(OP_FILL_AREA_GRADIENT)
                op.area = transformed_area^
                op.gradient = idx
                self.out.ops.append(op^)
        else:
            var op = Op(OP_FILL_AREA)
            op.area = transformed_area^
            op.color = p.color
            op.anti_alias = anti_alias
            self.out.ops.append(op^)

    def fill_rect(
        mut self,
        rect: SIMD[DType.float32, 4],
        radii: SIMD[DType.float32, 4],
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        var p = paint.copy()
        var op_opacity = clamp_alpha(opacity)
        if (
            op_opacity <= ALPHA_EPS
            or not world_transform.is_finite()
            or not (isfinite(rect[0]) and isfinite(rect[1]) and isfinite(rect[2]) and isfinite(rect[3]))
            or rect[2] <= 0.0
            or rect[3] <= 0.0
        ):
            return
        p = p.with_opacity(op_opacity)
        if p.is_invisible():
            return
        var clean_radii = SIMD[DType.float32, 4](0.0)
        for i in range(4):
            clean_radii[i] = max(radii[i], 0.0) if isfinite(radii[i]) else 0.0
        var m = world_transform.m
        var sx = m[0]
        var sy = m[3]
        var tx = m[4]
        var ty = m[5]
        if not self.has_active_clip() and anti_alias and world_transform.is_axis_aligned_positive():
            var world_rect = SIMD[DType.float32, 4](rect[0] * sx + tx, rect[1] * sy + ty, rect[2] * sx, rect[3] * sy)
            if not (
                isfinite(world_rect[0]) and isfinite(world_rect[1])
                and isfinite(world_rect[2]) and isfinite(world_rect[3])
            ) or world_rect[2] <= 0.0 or world_rect[3] <= 0.0:
                return
            var r_scale = min(sx, sy)
            var world_radii = clean_radii * r_scale
            if p.is_gradient:
                var transformed = p.gradient.transformed(InlineArrayF6(world_transform.m))
                if not transformed.is_empty():
                    var idx = self.out.push_gradient(transformed^)
                    var op = Op(OP_RECT_GRADIENT)
                    op.rect = world_rect
                    op.radii = world_radii
                    op.gradient = idx
                    self.out.ops.append(op^)
            else:
                var uniform = world_radii[0] == world_radii[1] and world_radii[0] == world_radii[2] and world_radii[0] == world_radii[3]
                var op = Op(OP_RECT if uniform else OP_RECT_CORNERS)
                op.rect = world_rect
                op.radius = world_radii[0]
                op.radii = world_radii
                op.color = p.color
                self.out.ops.append(op^)
            return

        var points: List[V2]
        if self.has_active_clip():
            rounded_rect_points_into(rect, clean_radii, self.scratch.rect_pts)
            if len(self.scratch.rect_pts) < 3:
                return
            var clipped = clip_polygon_with(
                self.scratch.clips,
                self.scratch.rect_pts,
                Optional[Affine2](world_transform),
                self.scratch.clip_a,
                self.scratch.clip_b,
            )
            if not clipped:
                return
            points = clipped.value().copy()
        else:
            # libm trig like Rust `f32::sin_cos`; rune_shape.rounded_rect_points also calls libm now (same vertices).
            points = rounded_rect_points_libm(rect, clean_radii)
            if len(points) < 3:
                return
            for i in range(len(points)):
                points[i] = world_transform.transform_point(points[i])
        self.emit_simple_fill(points^, anti_alias, p^, world_transform)

    def stroke_path(
        mut self,
        path: Path,
        width: Float32,
        cap: LineCap,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        var op_opacity = clamp_alpha(opacity)
        if op_opacity <= ALPHA_EPS or not world_transform.is_finite() or not isfinite(width) or width <= 0.0:
            return
        var eff_alpha = clamp_alpha(color.a) * op_opacity
        if eff_alpha <= ALPHA_EPS:
            return
        var eff_width = width * world_transform.stroke_scale() if scale_width else width
        if not isfinite(eff_width) or eff_width <= 0.0:
            return
        var eff_color = color
        eff_color.a = eff_alpha
        var transform = _xf(world_transform)
        var clipped = self.has_active_clip()
        for s in range(len(path.subpaths)):
            if len(path.subpaths[s].points) < 2:
                continue
            var sub_points = path.subpaths[s].points.copy()
            var sub_closed = path.subpaths[s].closed
            if clipped:
                var runs = clip_polyline_runs(self.scratch.clips, sub_points, sub_closed, transform)
                for r in range(len(runs)):
                    var op = Op(OP_STROKE)
                    op.points = runs[r].copy()
                    op.closed = False
                    op.width = eff_width
                    op.cap = cap
                    op.color = eff_color
                    self.out.ops.append(op^)
            else:
                var op = Op(OP_STROKE)
                op.points = transform_points(sub_points, transform)
                op.closed = sub_closed
                op.width = eff_width
                op.cap = cap
                op.color = eff_color
                self.out.ops.append(op^)

    def end_scene(mut self):
        pass
