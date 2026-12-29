# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/item.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Drawable vector leaf (`VectorShape`) and geometry primitives (`VectorGeometry`) (78.3).

Ported: `VectorGeometry` (path, area, morph, rect, ellipse; duration, is_constant, activity_at),
`VectorShape` (constructors `path`, `area`, `morph`, `rect`, `rounded_rect`, `rounded_rect_corners`,
`animated_rect`, `circle`, `ellipse`; builders; `duration`, `is_constant`, `activity_at`), and the
sampling helpers for `Track[V2]`, `Track[V4]` and `Track[Transform2D]` (`VectorLerp` for `[f32; 2]`,
`[f32; 4]` and `Transform2D`).

Deviations: `VectorGeometry` is a tagged struct (`kind`) with one field per variant, not an enum.
Track equality for the generic activity helpers goes through `V2Value`, `V4Value` and `TransformValue`.
`Option<String>` is `Optional[String]`. Builders take and return `var self`.

Deferred (one reason each):
- `VectorShape::svg(d)`: needs `Path::from_svg`, which the rune_shape Mojo port does not expose.
- `mod emit` (`VectorShape` emit into `VectorSink`): 78.5 (item/emit.mojo) adds the `emit` method.
"""

from std.math import isfinite

from rune_core.color import Color
from rune_shape.path import Path
from rune_shape.shape_area import Area
from rune_shape.stroke_core import FillRule
from rune_vector.morph.mod import MorphPath, MorphSegment
from rune_vector.style import VectorFill, VectorStroke, max_dur
from rune_vector.track import (
    Track,
    TrackActivity,
    TrackKey,
    lerp_f32,
    sample_step,
    track_activity_at,
    track_is_constant,
)
from rune_vector.transform import Transform2D

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]

comptime GEOM_PATH: Int = 0
comptime GEOM_AREA: Int = 1
comptime GEOM_MORPH: Int = 2
comptime GEOM_RECT: Int = 3
comptime GEOM_ELLIPSE: Int = 4


struct V2Value(Copyable, Deinitable, Equatable):
    """`[f32; 2]` wrapped with `==` for the generic track helpers."""

    var v: V2

    def __init__(out self, v: V2):
        self.v = v

    def __eq__(self, other: Self) -> Bool:
        return self.v[0] == other.v[0] and self.v[1] == other.v[1]


struct V4Value(Copyable, Deinitable, Equatable):
    """`[f32; 4]` wrapped with `==` for the generic track helpers."""

    var v: V4

    def __init__(out self, v: V4):
        self.v = v

    def __eq__(self, other: Self) -> Bool:
        return (
            self.v[0] == other.v[0] and self.v[1] == other.v[1] and self.v[2] == other.v[2] and self.v[3] == other.v[3]
        )


struct TransformValue(Copyable, Deinitable, Equatable):
    """`Transform2D` wrapped with field-wise `==` for the generic track helpers."""

    var t: Transform2D

    def __init__(out self, var t: Transform2D):
        self.t = t^

    def __eq__(self, other: Self) -> Bool:
        return (
            self.t.translate[0] == other.t.translate[0]
            and self.t.translate[1] == other.t.translate[1]
            and self.t.scale[0] == other.t.scale[0]
            and self.t.scale[1] == other.t.scale[1]
            and self.t.rotate == other.t.rotate
            and self.t.skew[0] == other.t.skew[0]
            and self.t.skew[1] == other.t.skew[1]
            and self.t.pivot[0] == other.t.pivot[0]
            and self.t.pivot[1] == other.t.pivot[1]
        )


def _lerp_v2(a: V2, b: V2, t: Float32) -> V2:
    return V2(lerp_f32(a[0], b[0], t), lerp_f32(a[1], b[1], t))


def _lerp_v4(a: V4, b: V4, t: Float32) -> V4:
    return V4(
        lerp_f32(a[0], b[0], t),
        lerp_f32(a[1], b[1], t),
        lerp_f32(a[2], b[2], t),
        lerp_f32(a[3], b[3], t),
    )


def _lerp_transform(a: Transform2D, b: Transform2D, t: Float32) -> Transform2D:
    """`VectorLerp for Transform2D`: exact at `t == 0` and `t == 1`, field-wise otherwise."""
    if not isfinite(t) or t == 0.0:
        return a.copy()
    if t == 1.0:
        return b.copy()
    var out = Transform2D()
    out.translate = _lerp_v2(a.translate, b.translate, t)
    out.scale = _lerp_v2(a.scale, b.scale, t)
    out.rotate = lerp_f32(a.rotate, b.rotate, t)
    out.skew = _lerp_v2(a.skew, b.skew, t)
    out.pivot = _lerp_v2(a.pivot, b.pivot, t)
    return out^


def sample_v2_track(track: Track[V2], time_secs: Float64) -> V2:
    """`Track::sample` for `[f32; 2]`."""
    var constant = track.as_constant()
    if constant:
        return constant.value()
    if len(track.keys) == 0:
        return V2(0.0, 0.0)
    var step = sample_step[V2](track.keys, time_secs)
    if step.seg < 0:
        return track.keys[step.index].value
    return _lerp_v2(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def sample_v4_track(track: Track[V4], time_secs: Float64) -> V4:
    """`Track::sample` for `[f32; 4]`."""
    var constant = track.as_constant()
    if constant:
        return constant.value()
    if len(track.keys) == 0:
        return V4(0.0, 0.0, 0.0, 0.0)
    var step = sample_step[V4](track.keys, time_secs)
    if step.seg < 0:
        return track.keys[step.index].value
    return _lerp_v4(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def sample_transform_track(track: Track[Transform2D], time_secs: Float64) -> Transform2D:
    """`Track::sample` for `Transform2D`."""
    var constant = track.as_constant()
    if constant:
        return constant.value().copy()
    if len(track.keys) == 0:
        return Transform2D()
    var step = sample_step[Transform2D](track.keys, time_secs)
    if step.seg < 0:
        return track.keys[step.index].value.copy()
    return _lerp_transform(track.keys[step.seg].value, track.keys[step.seg + 1].value, step.t)


def _v2_track_values(track: Track[V2]) -> Track[V2Value]:
    var keys = List[TrackKey[V2Value]]()
    for i in range(len(track.keys)):
        keys.append(TrackKey[V2Value](track.keys[i].time, V2Value(track.keys[i].value), track.keys[i].easing.copy()))
    var constant = Optional[V2Value](None)
    if track.const_value:
        constant = Optional[V2Value](V2Value(track.const_value.value()))
    return Track[V2Value](constant^, keys^)


def _v4_track_values(track: Track[V4]) -> Track[V4Value]:
    var keys = List[TrackKey[V4Value]]()
    for i in range(len(track.keys)):
        keys.append(TrackKey[V4Value](track.keys[i].time, V4Value(track.keys[i].value), track.keys[i].easing.copy()))
    var constant = Optional[V4Value](None)
    if track.const_value:
        constant = Optional[V4Value](V4Value(track.const_value.value()))
    return Track[V4Value](constant^, keys^)


def _transform_track_values(track: Track[Transform2D]) -> Track[TransformValue]:
    var keys = List[TrackKey[TransformValue]]()
    for i in range(len(track.keys)):
        keys.append(
            TrackKey[TransformValue](
                track.keys[i].time, TransformValue(track.keys[i].value.copy()), track.keys[i].easing.copy()
            )
        )
    var constant = Optional[TransformValue](None)
    if track.const_value:
        constant = Optional[TransformValue](TransformValue(track.const_value.value().copy()))
    return Track[TransformValue](constant^, keys^)


def _v2_constant(v: V2) -> Track[V2]:
    return Track[V2].constant(v)


def _v4_constant(v: V4) -> Track[V4]:
    return Track[V4].constant(v)


struct VectorGeometry(Copyable):
    """A shape's outline: a flattened path, a pre-triangulated area, a morph, an animated rectangle
    (`origin`, `size`, `radii`) or an animated ellipse (`center`, `radius`). `kind` selects the variant."""

    var kind: Int
    var path: Path
    var area: Area
    var morph: MorphPath
    var origin: Track[V2]
    var size: Track[V2]
    var radii: Track[V4]
    var center: Track[V2]
    var radius: Track[V2]

    def __init__(
        out self,
        kind: Int,
        var path: Path,
        var area: Area,
        var morph: MorphPath,
        var origin: Track[V2],
        var size: Track[V2],
        var radii: Track[V4],
        var center: Track[V2],
        var radius: Track[V2],
    ):
        self.kind = kind
        self.path = path^
        self.area = area^
        self.morph = morph^
        self.origin = origin^
        self.size = size^
        self.radii = radii^
        self.center = center^
        self.radius = radius^

    @staticmethod
    def _base(kind: Int) -> VectorGeometry:
        return VectorGeometry(
            kind,
            Path(),
            Area(FillRule.NonZero),
            MorphPath(Track[Path].constant(Path()), List[MorphSegment]()),
            _v2_constant(V2(0.0, 0.0)),
            _v2_constant(V2(0.0, 0.0)),
            _v4_constant(V4(0.0, 0.0, 0.0, 0.0)),
            _v2_constant(V2(0.0, 0.0)),
            _v2_constant(V2(0.0, 0.0)),
        )

    @staticmethod
    def from_path(var path: Path) -> VectorGeometry:
        var g = VectorGeometry._base(GEOM_PATH)
        g.path = path^
        return g^

    @staticmethod
    def from_area(var area: Area) -> VectorGeometry:
        var g = VectorGeometry._base(GEOM_AREA)
        g.area = area^
        return g^

    @staticmethod
    def from_morph(var morph: MorphPath) -> VectorGeometry:
        var g = VectorGeometry._base(GEOM_MORPH)
        g.morph = morph^
        return g^

    @staticmethod
    def rect(var origin: Track[V2], var size: Track[V2], var radii: Track[V4]) -> VectorGeometry:
        var g = VectorGeometry._base(GEOM_RECT)
        g.origin = origin^
        g.size = size^
        g.radii = radii^
        return g^

    @staticmethod
    def ellipse(var center: Track[V2], var radius: Track[V2]) -> VectorGeometry:
        var g = VectorGeometry._base(GEOM_ELLIPSE)
        g.center = center^
        g.radius = radius^
        return g^

    def duration(self) -> Float32:
        if self.kind == GEOM_PATH or self.kind == GEOM_AREA:
            return 0.0
        if self.kind == GEOM_MORPH:
            return self.morph.duration()
        if self.kind == GEOM_RECT:
            return max_dur(max_dur(self.origin.duration(), self.size.duration()), self.radii.duration())
        return max_dur(self.center.duration(), self.radius.duration())

    def is_constant(self) -> Bool:
        if self.kind == GEOM_PATH or self.kind == GEOM_AREA:
            return True
        if self.kind == GEOM_MORPH:
            return self.morph.is_constant()
        if self.kind == GEOM_RECT:
            return (
                track_is_constant(_v2_track_values(self.origin))
                and track_is_constant(_v2_track_values(self.size))
                and track_is_constant(_v4_track_values(self.radii))
            )
        return track_is_constant(_v2_track_values(self.center)) and track_is_constant(
            _v2_track_values(self.radius)
        )

    def activity_at(self, t: Float64, forward: Bool) -> TrackActivity:
        if self.kind == GEOM_PATH or self.kind == GEOM_AREA:
            return TrackActivity.static_activity()
        if self.kind == GEOM_MORPH:
            return self.morph.activity_at(t, forward)
        if self.kind == GEOM_RECT:
            var a = track_activity_at(_v2_track_values(self.origin), t, forward)
            a = a.merge(track_activity_at(_v2_track_values(self.size), t, forward), forward)
            return a.merge(track_activity_at(_v4_track_values(self.radii), t, forward), forward)
        var b = track_activity_at(_v2_track_values(self.center), t, forward)
        return b.merge(track_activity_at(_v2_track_values(self.radius), t, forward), forward)


struct VectorShape(Copyable):
    """A single drawable vector leaf with optional fill, optional stroke, transform, and opacity."""

    var name: Optional[String]
    var geometry: VectorGeometry
    var fill: Optional[VectorFill]
    var stroke: Optional[VectorStroke]
    var transform: Track[Transform2D]
    var opacity: Track[Float32]
    var visible: Bool
    var stroke_first: Bool

    def __init__(out self, var geometry: VectorGeometry):
        self.name = None
        self.geometry = geometry^
        self.fill = None
        self.stroke = None
        self.transform = Track[Transform2D].constant(Transform2D())
        self.opacity = Track[Float32].constant(1.0)
        self.visible = True
        self.stroke_first = False

    @staticmethod
    def path(var path: Path) -> VectorShape:
        """A shape from a flattened `Path`."""
        return VectorShape(VectorGeometry.from_path(path^))

    @staticmethod
    def area(var area: Area) -> VectorShape:
        """A shape from a pre-triangulated `Area`."""
        return VectorShape(VectorGeometry.from_area(area^))

    @staticmethod
    def morph(var morph: MorphPath) -> VectorShape:
        """A shape driven by a pre-aligned `MorphPath`."""
        return VectorShape(VectorGeometry.from_morph(morph^))

    @staticmethod
    def rect(rect: V4) -> VectorShape:
        """A sharp axis-aligned rectangle `[x, y, width, height]`."""
        return VectorShape.rounded_rect_corners(rect, V4(0.0, 0.0, 0.0, 0.0))

    @staticmethod
    def rounded_rect(rect: V4, radius: Float32) -> VectorShape:
        """A rounded rectangle with a uniform corner `radius`."""
        return VectorShape.rounded_rect_corners(rect, V4(radius, radius, radius, radius))

    @staticmethod
    def rounded_rect_corners(rect: V4, radii: V4) -> VectorShape:
        """A rounded rectangle with per-corner `radii` `[top_left, top_right, bottom_right, bottom_left]`."""
        return VectorShape.animated_rect(
            _v2_constant(V2(rect[0], rect[1])), _v2_constant(V2(rect[2], rect[3])), _v4_constant(radii)
        )

    @staticmethod
    def animated_rect(var origin: Track[V2], var size: Track[V2], var radii: Track[V4]) -> VectorShape:
        """A rectangle with individually animatable `origin`, `size` and `radii`."""
        return VectorShape(VectorGeometry.rect(origin^, size^, radii^))

    @staticmethod
    def circle(var center: Track[V2], radius: Float32) -> VectorShape:
        """A circle centred at `center` with uniform `radius`."""
        return VectorShape.ellipse(center^, _v2_constant(V2(radius, radius)))

    @staticmethod
    def ellipse(var center: Track[V2], var radius: Track[V2]) -> VectorShape:
        """An ellipse with static or animated `center` and `radius = [rx, ry]`."""
        return VectorShape(VectorGeometry.ellipse(center^, radius^))

    def set_name(var self, name: String) -> VectorShape:
        self.name = name
        return self^

    def set_fill(var self, var fill: VectorFill) -> VectorShape:
        self.fill = fill^
        return self^

    def fill_color(var self, var color: Track[Color]) -> VectorShape:
        """Shorthand for `set_fill(VectorFill.solid(color))`."""
        return self^.set_fill(VectorFill.solid(color^))

    def set_stroke(var self, var stroke: VectorStroke) -> VectorShape:
        self.stroke = stroke^
        return self^

    def stroke_color(var self, var color: Track[Color], var width: Track[Float32]) -> VectorShape:
        """Shorthand for `set_stroke(VectorStroke(color, width))`."""
        return self^.set_stroke(VectorStroke(color^, width^))

    def set_transform(var self, var transform: Track[Transform2D]) -> VectorShape:
        self.transform = transform^
        return self^

    def set_opacity(var self, var opacity: Track[Float32]) -> VectorShape:
        """Local opacity multiplier (`0.0..=1.0`, static or animated)."""
        self.opacity = opacity^
        return self^

    def set_visible(var self, visible: Bool) -> VectorShape:
        self.visible = visible
        return self^

    def set_stroke_first(var self, stroke_first: Bool) -> VectorShape:
        """When `True`, draws the stroke before the fill (`paint-order: stroke fill`)."""
        self.stroke_first = stroke_first
        return self^

    def duration(self) -> Float32:
        if not self.visible:
            return 0.0
        var d = self.geometry.duration()
        d = max_dur(d, self.transform.duration())
        d = max_dur(d, self.opacity.duration())
        if self.fill:
            d = max_dur(d, self.fill.value().duration())
        if self.stroke:
            d = max_dur(d, self.stroke.value().duration())
        return d

    def is_constant(self) -> Bool:
        if not self.visible:
            return True
        if not (
            self.geometry.is_constant()
            and track_is_constant(_transform_track_values(self.transform))
            and track_is_constant(self.opacity)
        ):
            return False
        if self.fill and not self.fill.value().is_constant():
            return False
        if self.stroke and not self.stroke.value().is_constant():
            return False
        return True

    def activity_at(self, t: Float64, forward: Bool) -> TrackActivity:
        if not self.visible or (not self.fill and not self.stroke):
            return TrackActivity.static_activity()
        var act = self.geometry.activity_at(t, forward)
        act = act.merge(track_activity_at(_transform_track_values(self.transform), t, forward), forward)
        act = act.merge(track_activity_at(self.opacity, t, forward), forward)
        if self.fill:
            act = act.merge(self.fill.value().activity_at(t, forward), forward)
        if self.stroke:
            act = act.merge(self.stroke.value().activity_at(t, forward), forward)
        return act^
