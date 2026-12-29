# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/style.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Animated fill and stroke styles (`VectorPaint`, `VectorFill`, `VectorStroke`) (78.3).

Ported: `max_dur`, `VectorPaint` (sample, duration, is_constant, activity_at), `VectorFill` (builders,
duration, is_constant, activity_at), `VectorStroke` (builders, is_styled, resolved_style, duration,
is_constant, activity_at, is_full_trim), and the sampling and lerp helpers the tracks need:
`sample_f32_track`, `sample_color_track`, `sample_gradient_track`, `lerp_gradient` (the upstream
`VectorLerp for ShapeGradient`).

Deviations: `VectorPaint` is a tagged struct (`is_gradient`) holding two tracks, not an enum. Track
sampling and activity are free functions per value type, because Mojo 1.3 has no trait-bound method
on `Track` and no function-typed parameters. `Gradient` has no `Equatable` conformance in Mojo, so
track equality goes through `GradientValue`. The `From` conversions are static constructors.

Deferred: none in this file.
"""

from std.math import isfinite, isnan

from rune_core.color import Color
from rune_shape.shape_gradient import Gradient, F2, InlineArrayF6, KIND_LINEAR, KIND_LINEAR_ANGLE, KIND_RADIAL
from rune_shape.stroke_core import DEFAULT_MITER_LIMIT, MAX_MITER_LIMIT, FillRule, LineCap, LineJoin, StrokeStyle
from rune_vector.sink.mod import ResolvedPaint
from rune_vector.transform import Affine2
from rune_vector.track import (
    Track,
    TrackActivity,
    TrackKey,
    lerp_color,
    lerp_f32,
    sample_step,
    track_activity_at,
    track_is_constant,
)

comptime GRADIENT_STOP_DEDUP_EPS: Float32 = 1e-4
comptime MAX_GRADIENT_STOPS: Int = 64


def max_dur(a: Float32, b: Float32) -> Float32:
    """The larger of two durations, with non-finite and negative values treated as `0`."""
    var x = a if (isfinite(a) and a > 0.0) else Float32(0.0)
    var y = b if (isfinite(b) and b > 0.0) else Float32(0.0)
    return max(x, y)


struct GradientValue(Copyable, Deinitable, Equatable):
    """`Gradient` wrapped with `==` so the generic `track_*` helpers accept `Track[Gradient]`."""

    var g: Gradient

    def __init__(out self, var g: Gradient):
        self.g = g^

    def __eq__(self, other: Self) -> Bool:
        return self.g == other.g


def _gradient_values(track: Track[Gradient]) -> Track[GradientValue]:
    var keys = List[TrackKey[GradientValue]]()
    for i in range(len(track.keys)):
        keys.append(
            TrackKey[GradientValue](
                track.keys[i].time, GradientValue(track.keys[i].value.copy()), track.keys[i].easing.copy()
            )
        )
    var constant = Optional[GradientValue](None)
    if track.const_value:
        constant = Optional[GradientValue](GradientValue(track.const_value.value().copy()))
    return Track[GradientValue](constant^, keys^)


def sample_f32_track(track: Track[Float32], time_secs: Float64) -> Float32:
    """`Track::sample` for `f32` (`VectorLerp for f32`)."""
    var constant = track.as_constant()
    if constant:
        return constant.value()
    if len(track.keys) == 0:
        return 0.0
    var step = sample_step[Float32](track.keys, time_secs)
    if step.seg < 0:
        return track.keys[step.index].value
    return lerp_f32(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def sample_color_track(track: Track[Color], time_secs: Float64) -> Color:
    """`Track::sample` for `Color` (premultiplied OKLab lerp)."""
    var constant = track.as_constant()
    if constant:
        return constant.value().copy()
    if len(track.keys) == 0:
        return Color.TRANSPARENT()
    var step = sample_step[Color](track.keys, time_secs)
    if step.seg < 0:
        return track.keys[step.index].value.copy()
    return lerp_color(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def sample_gradient_track(track: Track[Gradient], time_secs: Float64) -> Gradient:
    """`Track::sample` for `Gradient` (`lerp_gradient` between keys)."""
    var constant = track.as_constant()
    if constant:
        return constant.value().copy()
    if len(track.keys) == 0:
        return Gradient(KIND_LINEAR)
    var step = sample_step[Gradient](track.keys, time_secs)
    if step.seg < 0:
        return track.keys[step.index].value.copy()
    return lerp_gradient(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def _lerp_f2(a: F2, b: F2, t: Float32) -> F2:
    return F2(lerp_f32(a[0], b[0], t), lerp_f32(a[1], b[1], t))


def _kind_geometry(src: Gradient, dst_kind: Int) -> Gradient:
    """A gradient of `dst_kind` carrying only the geometry fields `src` provides."""
    var g = Gradient(dst_kind)
    if dst_kind == KIND_LINEAR:
        g.start = src.start
        g.end = src.end
    elif dst_kind == KIND_LINEAR_ANGLE:
        g.angle = src.angle
    else:
        g.center = src.center
        g.radius = src.radius
        g.rotation = src.rotation
    return g^


def lerp_gradient(a: Gradient, b: Gradient, t: Float32) -> Gradient:
    """`VectorLerp for ShapeGradient`: geometry lerps per kind (a kind change switches at `t = 0.5`),
    stops lerp pairwise when counts match, else merge positions and sample both gradients."""
    if not isfinite(t) or t <= 0.0 or a == b:
        return a.copy()
    if t >= 1.0:
        return b.copy()
    if a.is_empty():
        return b.with_alpha(t)
    if b.is_empty():
        return a.with_alpha(1.0 - t)
    var kind_g: Gradient
    if a.kind == b.kind and a.kind == KIND_LINEAR:
        kind_g = Gradient(KIND_LINEAR)
        kind_g.start = _lerp_f2(a.start, b.start, t)
        kind_g.end = _lerp_f2(a.end, b.end, t)
    elif a.kind == b.kind and a.kind == KIND_LINEAR_ANGLE:
        kind_g = Gradient(KIND_LINEAR_ANGLE)
        kind_g.angle = lerp_f32(a.angle, b.angle, t)
    elif a.kind == b.kind:
        kind_g = Gradient(KIND_RADIAL)
        kind_g.center = _lerp_f2(a.center, b.center, t)
        kind_g.radius = F2(
            max(lerp_f32(a.radius[0], b.radius[0], t), Float32(1e-4)),
            max(lerp_f32(a.radius[1], b.radius[1], t), Float32(1e-4)),
        )
        kind_g.rotation = lerp_f32(a.rotation, b.rotation, t)
    else:
        kind_g = _kind_geometry(a if t < 0.5 else b, a.kind if t < 0.5 else b.kind)

    var positions = List[Float32]()
    var colors = List[Color]()
    if len(a.positions) == len(b.positions):
        for i in range(len(a.positions)):
            var p = min(max(lerp_f32(a.positions[i], b.positions[i], t), Float32(0.0)), Float32(1.0))
            positions.append(p)
            colors.append(lerp_color(a.colors[i], b.colors[i], t))
    else:
        var merged = List[Float32]()
        for i in range(len(a.positions)):
            merged.append(a.positions[i])
        for i in range(len(b.positions)):
            merged.append(b.positions[i])
        # Insertion sort (ascending); stop positions are finite.
        for i in range(1, len(merged)):
            var j = i
            while j > 0 and merged[j] < merged[j - 1]:
                var tmp = merged[j]
                merged[j] = merged[j - 1]
                merged[j - 1] = tmp
                j -= 1
        var unique = List[Float32]()
        for i in range(len(merged)):
            var p = merged[i]
            if len(unique) == 0 or abs(p - unique[len(unique) - 1]) > GRADIENT_STOP_DEDUP_EPS:
                unique.append(p)
                if len(unique) >= MAX_GRADIENT_STOPS:
                    break
        for i in range(len(unique)):
            var p = unique[i]
            positions.append(p)
            colors.append(lerp_color(a.sample(p), b.sample(p), t))
    return Gradient.from_kind_and_stops(kind_g, positions, colors)


struct VectorPaint(Copyable):
    """Animated fill paint: a solid (or keyframed) colour, or a linear/radial gradient. `is_gradient`
    selects which track is used."""

    var is_gradient: Bool
    var solid: Track[Color]
    var gradient: Track[Gradient]

    def __init__(out self, is_gradient: Bool, var solid: Track[Color], var gradient: Track[Gradient]):
        self.is_gradient = is_gradient
        self.solid = solid^
        self.gradient = gradient^

    @staticmethod
    def from_color(var track: Track[Color]) -> VectorPaint:
        return VectorPaint(False, track^, Track[Gradient].constant(Gradient(KIND_LINEAR)))

    @staticmethod
    def from_gradient(var track: Track[Gradient]) -> VectorPaint:
        return VectorPaint(True, Track[Color].constant(Color.TRANSPARENT()), track^)

    def sample(self, t: Float64) -> ResolvedPaint:
        if self.is_gradient:
            return ResolvedPaint.linear_gradient(sample_gradient_track(self.gradient, t))
        return ResolvedPaint.solid(sample_color_track(self.solid, t))

    def duration(self) -> Float32:
        if self.is_gradient:
            return self.gradient.duration()
        return self.solid.duration()

    def is_constant(self) -> Bool:
        if self.is_gradient:
            return track_is_constant(_gradient_values(self.gradient))
        return track_is_constant(self.solid)

    def activity_at(self, t: Float64, forward: Bool) -> TrackActivity:
        if self.is_gradient:
            return track_activity_at(_gradient_values(self.gradient), t, forward)
        return track_activity_at(self.solid, t, forward)


struct VectorFill(Copyable):
    """Fill style attached to a `VectorShape`: a paint, a compound fill rule, antialiasing and an
    opacity multiplier track."""

    var paint: VectorPaint
    var rule: FillRule
    var anti_alias: Bool
    var opacity: Track[Float32]

    def __init__(out self, var paint: VectorPaint):
        self.paint = paint^
        self.rule = FillRule.NonZero
        self.anti_alias = True
        self.opacity = Track[Float32].constant(1.0)

    @staticmethod
    def solid(var color: Track[Color]) -> VectorFill:
        return VectorFill(VectorPaint.from_color(color^))

    @staticmethod
    def solid_color(color: Color) -> VectorFill:
        return VectorFill(VectorPaint.from_color(Track[Color].constant(color)))

    @staticmethod
    def gradient(var gradient: Track[Gradient]) -> VectorFill:
        return VectorFill(VectorPaint.from_gradient(gradient^))

    def rule_(var self, rule: FillRule) -> VectorFill:
        """Sets the compound fill rule (`NonZero` or `EvenOdd`)."""
        self.rule = rule
        return self^

    def even_odd(var self) -> VectorFill:
        return self^.rule_(FillRule.EvenOdd)

    def crisp(var self) -> VectorFill:
        """Disables edge antialiasing (`shape-rendering="crispEdges"`) for solid fills."""
        self.anti_alias = False
        return self^

    def set_anti_alias(var self, anti_alias: Bool) -> VectorFill:
        self.anti_alias = anti_alias
        return self^

    def set_opacity(var self, var opacity: Track[Float32]) -> VectorFill:
        """Sets an independent fill opacity multiplier (`0.0..=1.0`, static or animated)."""
        self.opacity = opacity^
        return self^

    def duration(self) -> Float32:
        return max_dur(self.paint.duration(), self.opacity.duration())

    def is_constant(self) -> Bool:
        return self.paint.is_constant() and track_is_constant(self.opacity)

    def activity_at(self, t: Float64, forward: Bool) -> TrackActivity:
        return self.paint.activity_at(t, forward).merge(track_activity_at(self.opacity, t, forward), forward)


struct VectorStroke(Copyable):
    """Stroke style attached to a `VectorShape`, including independent per-stroke trim paths."""

    var color: Track[Color]
    var width: Track[Float32]
    var cap: LineCap
    var join: LineJoin
    var miter_limit: Float32
    var dash_array: List[Float32]
    var dash_offset: Track[Float32]
    var trim_start: Track[Float32]
    var trim_end: Track[Float32]
    var trim_offset: Track[Float32]
    var opacity: Track[Float32]
    var scale_width: Bool

    def __init__(out self, var color: Track[Color], var width: Track[Float32]):
        self.color = color^
        self.width = width^
        self.cap = LineCap.Round
        self.join = LineJoin.Round
        self.miter_limit = DEFAULT_MITER_LIMIT
        self.dash_array = List[Float32]()
        self.dash_offset = Track[Float32].constant(0.0)
        self.trim_start = Track[Float32].constant(0.0)
        self.trim_end = Track[Float32].constant(1.0)
        self.trim_offset = Track[Float32].constant(0.0)
        self.opacity = Track[Float32].constant(1.0)
        self.scale_width = True

    def set_cap(var self, cap: LineCap) -> VectorStroke:
        self.cap = cap
        return self^

    def set_join(var self, join: LineJoin) -> VectorStroke:
        self.join = join
        return self^

    def set_miter_limit(var self, limit: Float32) -> VectorStroke:
        """Miter ratio limit (`1.0..=MAX_MITER_LIMIT`; non-finite falls back to the default `4.0`)."""
        if isfinite(limit):
            self.miter_limit = min(max(limit, Float32(1.0)), MAX_MITER_LIMIT)
        else:
            self.miter_limit = DEFAULT_MITER_LIMIT
        return self^

    def set_dash_array(var self, var dashes: List[Float32]) -> VectorStroke:
        self.dash_array = dashes^
        return self^

    def set_dash_offset(var self, var offset: Track[Float32]) -> VectorStroke:
        self.dash_offset = offset^
        return self^

    def set_trim(var self, var start: Track[Float32], var end: Track[Float32]) -> VectorStroke:
        self.trim_start = start^
        self.trim_end = end^
        return self^

    def set_trim_offset(var self, var offset: Track[Float32]) -> VectorStroke:
        """Wrapping trim offset (`rem_euclid(1.0)`) for continuous spinning or travelling strokes."""
        self.trim_offset = offset^
        return self^

    def set_opacity(var self, var opacity: Track[Float32]) -> VectorStroke:
        self.opacity = opacity^
        return self^

    def set_scale_width(var self, scale_width: Bool) -> VectorStroke:
        self.scale_width = scale_width
        return self^

    def is_styled(self) -> Bool:
        return self.cap == LineCap.Square or self.join != LineJoin.Round or len(self.dash_array) > 0

    def resolved_style(self, t: Float64) -> StrokeStyle:
        var style = StrokeStyle().with_cap(self.cap).with_join(self.join).with_miter_limit(self.miter_limit)
        if len(self.dash_array) == 0:
            return style^
        var dashed = style^.with_dash_array(self.dash_array.copy())
        dashed = dashed^.with_dash_offset(sample_f32_track(self.dash_offset, t))
        return dashed^

    def duration(self) -> Float32:
        var d = max_dur(self.color.duration(), self.width.duration())
        d = max_dur(d, self.dash_offset.duration())
        d = max_dur(d, self.trim_start.duration())
        d = max_dur(d, self.trim_end.duration())
        d = max_dur(d, self.trim_offset.duration())
        return max_dur(d, self.opacity.duration())

    def is_constant(self) -> Bool:
        return (
            track_is_constant(self.color)
            and track_is_constant(self.width)
            and track_is_constant(self.dash_offset)
            and track_is_constant(self.trim_start)
            and track_is_constant(self.trim_end)
            and track_is_constant(self.trim_offset)
            and track_is_constant(self.opacity)
        )

    def activity_at(self, t: Float64, forward: Bool) -> TrackActivity:
        var a = track_activity_at(self.color, t, forward)
        a = a.merge(track_activity_at(self.width, t, forward), forward)
        a = a.merge(track_activity_at(self.dash_offset, t, forward), forward)
        a = a.merge(track_activity_at(self.trim_start, t, forward), forward)
        a = a.merge(track_activity_at(self.trim_end, t, forward), forward)
        a = a.merge(track_activity_at(self.trim_offset, t, forward), forward)
        return a.merge(track_activity_at(self.opacity, t, forward), forward)


def is_full_trim(start: Float32, end: Float32) -> Bool:
    """True when the normalised `[start, end]` span covers the whole path (NaN start is 0, NaN end is 1)."""
    var s = Float32(0.0) if isnan(start) else min(max(start, Float32(0.0)), Float32(1.0))
    var e = Float32(1.0) if isnan(end) else min(max(end, Float32(0.0)), Float32(1.0))
    return (e - s) >= 1.0 - 1e-6


struct GradientStop(Copyable):
    """One colour stop of a gradient (`ShapeGradient::stops()` element)."""

    var position: Float32
    var color: Color

    def __init__(out self, position: Float32, var color: Color):
        self.position = position
        self.color = color^


def gradient_stops(g: Gradient) -> List[GradientStop]:
    """The gradient's stops in order (`ShapeGradient::stops`)."""
    var out = List[GradientStop]()
    for i in range(len(g.positions)):
        out.append(GradientStop(g.positions[i], g.colors[i].copy()))
    return out^


def gradient_kind(g: Gradient) -> Int:
    """The gradient's geometry kind, one of `KIND_LINEAR`, `KIND_LINEAR_ANGLE`, `KIND_RADIAL`
    (`ShapeGradient::kind`)."""
    return g.kind


def gradient_transformed(g: Gradient, xf: Affine2) -> Gradient:
    """`ShapeGradient::transformed` for a rune_vector `Affine2`: the geometry is mapped, stops kept."""
    var v = InlineArrayF6.of(xf.m[0], xf.m[1], xf.m[2], xf.m[3], xf.m[4], xf.m[5])
    return g.transformed(v)
