# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/item/emit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Paints a `VectorShape` into a `VectorSink`: samples its geometry once, then emits its fill and
stroke in paint order (78.5).

Mojo has no methods defined outside their struct, so upstream `VectorShape::evaluate` is the free
function `evaluate_shape[S]`, and `emit_fill`/`emit_stroke` are free functions taking the shape.

Deviations:
- Upstream `evaluate` takes `impl VectorSink`. `VectorSink` in sink/mod.mojo declares
  `stroke_path_styled` (added in the 78.5 pass, as upstream does), so `StyledStrokeSink` is a
  refinement that adds nothing; `evaluate_shape` keeps that bound for `ShapeSink` (78.12) to conform.
- The thread-local `EVAL_SCRATCH` pool, its rest/trim hooks and the epoch guard are not ported: they
  only cap retained capacity and need thread-local storage. Each call uses a fresh `EmitScratch`;
  the painted output is identical.
- Morph and ellipse geometry use `MorphPath.sample` and `ellipse_path_into` into the scratch path
  (no `sample_into` pooling), with the same output.

Deferred (one reason each):
- Upstream has no `item/emit.rs` tests (0 test lines). Tests that paint through `ShapeSink`
  (the scene reentrant-sink test, the LiveShape sync test) wait for 78.12 and the trait fix above.
"""

from rune_core.color import Color
from rune_shape.path import Path, Subpath, V2
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import F4
from rune_shape.stroke_core import StrokeStyle
from rune_vector.item.mod import (
    GEOM_AREA,
    GEOM_ELLIPSE,
    GEOM_MORPH,
    GEOM_PATH,
    GEOM_RECT,
    VectorShape,
    sample_transform_track,
    sample_v2_track,
    sample_v4_track,
)
from rune_vector.morph.mod import ellipse_path_into, rounded_rect_path_into, trim_path_into
from rune_vector.morph.scratch import TrimScratch, recycle_path, take_points
from rune_vector.sink.mod import ALPHA_EPS, VectorSink, clamp_alpha
from rune_vector.style import VectorStroke, is_full_trim, sample_color_track, sample_f32_track
from rune_vector.transform import Affine2

from std.math import isfinite


trait StyledStrokeSink(VectorSink):
    """A `VectorSink` that also takes styled (caps, joins, dashes) strokes."""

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
        ...


struct EmitScratch(Movable):
    """Per-call buffers: the sampled geometry, the stroke base and trimmed outline, and trim scratch.
    `trim.spare` is the vertex-buffer pool shared by every helper that recycles into it."""

    var geom: Path
    var stroke_base: Path
    var trimmed: Path
    var trim: TrimScratch

    def __init__(out self):
        self.geom = Path()
        self.stroke_base = Path()
        self.trimmed = Path()
        self.trim = TrimScratch()


def _copy_contours_into(area: Area, mut spare: List[List[V2]], mut out: Path):
    """Replaces `out` with one closed subpath per contour of `area`."""
    recycle_path(out, spare)
    for i in range(area.contour_count()):
        var contour = area.contour(i)
        var points = take_points(spare, len(contour))
        for p in contour:
            points.append(p)
        var sub = Subpath()
        sub.points = points^
        sub.closed = True
        out.subpaths.append(sub^)


def _emit_fill[S: StyledStrokeSink](
    shape: VectorShape,
    t: Float64,
    world: Affine2,
    node_opacity: Float32,
    kind: Int,
    rect: F4,
    radii: F4,
    scratch: EmitScratch,
    mut sink: S,
):
    if not shape.fill:
        return
    var fill = shape.fill.value().copy()
    var opacity = node_opacity * clamp_alpha(sample_f32_track(fill.opacity, t))
    if opacity <= ALPHA_EPS:
        return
    var aa = fill.anti_alias
    var paint = fill.paint.sample(t)
    if kind == GEOM_PATH:
        sink.fill_path(scratch.geom, fill.rule, aa, paint, world, opacity)
    elif kind == GEOM_AREA:
        sink.fill_area(shape.geometry.area, aa, paint, world, opacity)
    else:
        sink.fill_rect(rect, radii, aa, paint, world, opacity)


def _stroke_path[S: StyledStrokeSink](
    stroke: VectorStroke,
    width: Float32,
    t: Float64,
    world: Affine2,
    opacity: Float32,
    color: Color,
    path: Path,
    mut sink: S,
):
    if stroke.is_styled():
        var style = stroke.resolved_style(t)
        sink.stroke_path_styled(path, width, style, color, stroke.scale_width, world, opacity)
    else:
        sink.stroke_path(path, width, stroke.cap, color, stroke.scale_width, world, opacity)


def _emit_stroke[S: StyledStrokeSink](
    shape: VectorShape,
    t: Float64,
    world: Affine2,
    node_opacity: Float32,
    kind: Int,
    rect: F4,
    radii: F4,
    mut scratch: EmitScratch,
    mut sink: S,
):
    if not shape.stroke:
        return
    var stroke = shape.stroke.value().copy()
    var opacity = node_opacity * clamp_alpha(sample_f32_track(stroke.opacity, t))
    if opacity <= ALPHA_EPS:
        return
    var width = sample_f32_track(stroke.width, t)
    if not isfinite(width) or width <= 0.0:
        return
    var color = sample_color_track(stroke.color, t)
    var ts = sample_f32_track(stroke.trim_start, t)
    var te = sample_f32_track(stroke.trim_end, t)
    var to = sample_f32_track(stroke.trim_offset, t)
    var full = is_full_trim(ts, te)

    # Non-path geometry is turned into a path in `stroke_base`; a path is used as sampled.
    if kind == GEOM_AREA:
        _copy_contours_into(shape.geometry.area, scratch.trim.spare, scratch.stroke_base)
    elif kind == GEOM_RECT:
        rounded_rect_path_into(rect, radii, scratch.trim.spare, scratch.stroke_base)

    if full:
        if kind == GEOM_PATH:
            _stroke_path(stroke, width, t, world, opacity, color, scratch.geom, sink)
        else:
            _stroke_path(stroke, width, t, world, opacity, color, scratch.stroke_base, sink)
        return

    if kind == GEOM_PATH:
        trim_path_into(scratch.geom, ts, te, to, scratch.trim, scratch.trimmed)
    else:
        trim_path_into(scratch.stroke_base, ts, te, to, scratch.trim, scratch.trimmed)
    if len(scratch.trimmed.subpaths) == 0:
        return
    _stroke_path(stroke, width, t, world, opacity, color, scratch.trimmed, sink)


def evaluate_shape[S: StyledStrokeSink](
    shape: VectorShape,
    t: Float64,
    parent_xform: Affine2,
    parent_opacity: Float32,
    mut sink: S,
):
    """Emits `shape` at time `t` under `parent_xform` and `parent_opacity` (upstream `VectorShape::evaluate`)."""
    if not shape.visible or (not shape.fill and not shape.stroke):
        return
    var node_opacity = parent_opacity * clamp_alpha(sample_f32_track(shape.opacity, t))
    if node_opacity <= ALPHA_EPS:
        return
    var world = parent_xform.concat(sample_transform_track(shape.transform, t).to_affine())
    if not world.is_finite():
        return

    # Sample the geometry once. Path, morph and ellipse end up in `scratch.geom`; area and rect
    # are read from the shape (area) or from `rect`/`radii` (rect).
    var scratch = EmitScratch()
    var kind = shape.geometry.kind
    var rect = F4(0.0, 0.0, 0.0, 0.0)
    var radii = F4(0.0, 0.0, 0.0, 0.0)
    if kind == GEOM_PATH:
        scratch.geom = shape.geometry.path.copy()
    elif kind == GEOM_MORPH:
        scratch.geom = shape.geometry.morph.sample(t)
        kind = GEOM_PATH
    elif kind == GEOM_RECT:
        var o = sample_v2_track(shape.geometry.origin, t)
        var s = sample_v2_track(shape.geometry.size, t)
        rect = F4(o[0], o[1], s[0], s[1])
        radii = sample_v4_track(shape.geometry.radii, t)
    elif kind == GEOM_ELLIPSE:
        ellipse_path_into(
            sample_v2_track(shape.geometry.center, t),
            sample_v2_track(shape.geometry.radius, t),
            scratch.trim.spare,
            scratch.geom,
        )
        kind = GEOM_PATH

    if shape.stroke_first:
        _emit_stroke(shape, t, world, node_opacity, kind, rect, radii, scratch, sink)
        _emit_fill(shape, t, world, node_opacity, kind, rect, radii, scratch, sink)
    else:
        _emit_fill(shape, t, world, node_opacity, kind, rect, radii, scratch, sink)
        _emit_stroke(shape, t, world, node_opacity, kind, rect, radii, scratch, sink)
