# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/scene.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of `scene.rs` (78.4): `VectorFit`, `VectorClip`, `VectorMatte`, `VectorGroup`, `VectorNode`, `VectorScene`.

Ported: `MAX_GROUP_DEPTH`, `VectorFit` (`transform`), the builders of every type, `node_count`, `is_empty`,
`is_indefinite`, `duration`, `is_static`, `activity_at`, `normalize_time`, and the generic `evaluate_with[S]`
walk over a `StyledStrokeSink` (a `VectorSink` that also takes styled strokes), groups, clip and matte
hooks, `active_at`, opacity and world-transform rules, and the shape arm (`evaluate_shape`, item/emit.mojo).
"""

from std.math import floor, isfinite

from rune_core.color import Color
from rune_shape.path import Path
from rune_shape.stroke_core import FillRule
from rune_vector.item.mod import VectorShape, sample_transform_track, _transform_track_values
from rune_vector.morph.mod import sample_path, path_track_activity_at, path_track_is_constant
from rune_vector.item.emit import StyledStrokeSink, evaluate_shape
from rune_vector.sink.mod import VectorMatteMode, VectorSink, clamp_alpha
from rune_vector.style import max_dur, sample_f32_track
from rune_vector.track import Track, TrackActivity, f32_time_eps, track_activity_at, track_is_constant
from rune_vector.transform import Affine2, Transform2D
from rune_shape.shape import Shape
from rune_vector.sink.shape_sink import ShapeSink

comptime V2 = SIMD[DType.float32, 2]

comptime MAX_GROUP_DEPTH: Int = 64
comptime ALPHA_EPS: Float32 = 1e-4


def transform_track_is_constant(track: Track[Transform2D]) -> Bool:
    return track_is_constant(_transform_track_values(track))


def transform_track_activity_at(track: Track[Transform2D], t: Float64, forward: Bool) -> TrackActivity:
    return track_activity_at(_transform_track_values(track), t, forward)


@fieldwise_init
struct VectorFit(Copyable, ImplicitlyCopyable, Equatable):
    """How a scene's `view_box` is placed inside a target viewport."""

    var kind: Int

    comptime STRETCH = VectorFit(0)
    comptime CONTAIN = VectorFit(1)
    comptime COVER = VectorFit(2)
    comptime NONE = VectorFit(3)

    def transform(self, view_box: V2, viewport: V2) -> Optional[Affine2]:
        """Root `Affine2` mapping `view_box` into `viewport`; `None` when a box dimension is non-finite or non-positive."""
        var bx = view_box[0]
        var by = view_box[1]
        var vw = viewport[0]
        var vh = viewport[1]
        if not (
            isfinite(bx)
            and isfinite(by)
            and isfinite(vw)
            and isfinite(vh)
            and bx > 0.0
            and by > 0.0
            and vw > 0.0
            and vh > 0.0
        ):
            return None
        var m: Affine2
        if self.kind == 0:
            m = Affine2.scale(vw / bx, vh / by)
        elif self.kind == 1:
            var s = min(vw / bx, vh / by)
            m = Affine2.translate((vw - bx * s) * 0.5, (vh - by * s) * 0.5).concat(Affine2.uniform_scale(s))
        elif self.kind == 2:
            var s = max(vw / bx, vh / by)
            m = Affine2.translate((vw - bx * s) * 0.5, (vh - by * s) * 0.5).concat(Affine2.uniform_scale(s))
        else:
            m = Affine2.IDENTITY()
        if m.is_finite():
            return m
        return None


struct VectorClip(Copyable):
    """Static or animated vector clip path attached to a `VectorGroup`."""

    var path: Track[Path]
    var rule: FillRule

    def __init__(out self, var path: Track[Path]):
        self.path = path^
        self.rule = FillRule.NonZero

    def set_rule(var self, rule: FillRule) -> VectorClip:
        self.rule = rule
        return self^


struct VectorMatte(Copyable):
    """Static or animated track matte attached to a `VectorGroup`."""

    var mode: VectorMatteMode
    var path: Track[Path]
    var rule: FillRule

    def __init__(out self, mode: VectorMatteMode, var path: Track[Path]):
        self.mode = mode
        self.path = path^
        self.rule = FillRule.NonZero

    def set_rule(var self, rule: FillRule) -> VectorMatte:
        self.rule = rule
        return self^


struct VectorGroup(Copyable):
    """Hierarchical vector group composing local transform and opacity over its child nodes."""

    var name: Optional[String]
    var transform: Track[Transform2D]
    var opacity: Track[Float32]
    var visible: Bool
    var time_range: Optional[V2]
    var clip: Optional[VectorClip]
    var matte: Optional[VectorMatte]
    var children: List[VectorNode]

    def __init__(out self):
        self.name = None
        self.transform = Track[Transform2D].constant(Transform2D())
        self.opacity = Track[Float32].constant(1.0)
        self.visible = True
        self.time_range = None
        self.clip = None
        self.matte = None
        self.children = List[VectorNode]()

    def set_name(var self, name: String) -> VectorGroup:
        self.name = name
        return self^

    def set_transform(var self, var transform: Track[Transform2D]) -> VectorGroup:
        self.transform = transform^
        return self^

    def set_opacity(var self, var opacity: Track[Float32]) -> VectorGroup:
        self.opacity = opacity^
        return self^

    def set_visible(var self, visible: Bool) -> VectorGroup:
        self.visible = visible
        return self^

    def set_time_range(var self, start_secs: Float32, end_secs: Float32) -> VectorGroup:
        """Restricts the group to `[start_secs, end_secs)`; non-finite bounds are ignored."""
        if isfinite(start_secs) and isfinite(end_secs):
            self.time_range = V2(max(start_secs, 0.0), max(end_secs, 0.0))
        return self^

    def set_clip(var self, var clip: VectorClip) -> VectorGroup:
        self.clip = clip^
        return self^

    def set_matte(var self, var matte: VectorMatte) -> VectorGroup:
        self.matte = matte^
        return self^

    def shape(var self, var shape: VectorShape) -> VectorGroup:
        self.children.append(VectorNode.of_shape(shape^))
        return self^

    def group(var self, var group: VectorGroup) -> VectorGroup:
        self.children.append(VectorNode.of_group(group^))
        return self^

    def push(mut self, var node: VectorNode):
        self.children.append(node^)

    def node_count(self, depth: Int) -> Int:
        if depth >= MAX_GROUP_DEPTH:
            return 1
        var total = 1
        for i in range(len(self.children)):
            total += self.children[i].node_count(depth + 1)
        return total

    def active_at(self, t: Float64, hold_end: Bool) -> Bool:
        if not self.time_range:
            return True
        var r = self.time_range.value()
        var s = Float64(r[0])
        var e = Float64(r[1])
        if not (isfinite(s) and isfinite(e)) or e <= s:
            return False
        var start = max(s, 0.0)
        var end = max(e, 0.0)
        if t + f32_time_eps(start) < start:
            return False
        if hold_end:
            return t <= end + f32_time_eps(end)
        return t + f32_time_eps(end) < end

    def summary(self, depth: Int, check_constant: Bool) -> Tuple[Float32, Bool]:
        if not self.visible or depth >= MAX_GROUP_DEPTH:
            return (0.0, check_constant)
        var d = max_dur(self.transform.duration(), self.opacity.duration())
        var constant = (
            check_constant
            and not self.time_range
            and transform_track_is_constant(self.transform)
            and track_is_constant(self.opacity)
        )
        if self.time_range:
            var r = self.time_range.value()
            if isfinite(r[0]) and isfinite(r[1]) and r[1] > r[0]:
                d = max_dur(d, r[1])
        if self.clip:
            d = max_dur(d, self.clip.value().path.duration())
            constant = constant and path_track_is_constant(self.clip.value().path)
        if self.matte:
            d = max_dur(d, self.matte.value().path.duration())
            constant = constant and path_track_is_constant(self.matte.value().path)
        for i in range(len(self.children)):
            var cs = self.children[i].summary(depth + 1, constant)
            d = max_dur(d, cs[0])
            constant = cs[1]
        return (d, constant)

    def activity_at(self, t: Float64, forward: Bool, depth: Int) -> TrackActivity:
        if not self.visible or len(self.children) == 0 or depth >= MAX_GROUP_DEPTH:
            return TrackActivity.static_activity()
        var range_wake = Optional[Float64](None)
        if self.time_range:
            var r = self.time_range.value()
            var s = Float64(r[0])
            var e = Float64(r[1])
            if not (isfinite(s) and isfinite(e)) or e <= s:
                return TrackActivity.static_activity()
            var start = max(s, 0.0)
            var end = max(e, 0.0)
            if forward:
                if t + f32_time_eps(start) < start:
                    return TrackActivity.hold_until(start)
                if t + f32_time_eps(end) >= end:
                    return TrackActivity.static_activity()
                range_wake = Optional[Float64](end)
            else:
                var start_eps = f32_time_eps(start)
                var end_eps = f32_time_eps(end)
                if t > end + end_eps:
                    return TrackActivity.hold_until(end)
                if t + end_eps >= end:
                    return TrackActivity.changing()
                if t + start_eps < start:
                    return TrackActivity.static_activity()
                if start > 0.0:
                    if t <= start + start_eps:
                        return TrackActivity.changing()
                    range_wake = Optional[Float64](start)
        var act = transform_track_activity_at(self.transform, t, forward).merge(
            track_activity_at(self.opacity, t, forward), forward
        )
        if self.clip:
            act = act.merge(path_track_activity_at(self.clip.value().path, t, forward), forward)
        if self.matte:
            act = act.merge(path_track_activity_at(self.matte.value().path, t, forward), forward)
        if act.kind == 2:
            return act^
        for i in range(len(self.children)):
            act = act.merge(self.children[i].activity_at(t, forward, depth + 1), forward)
            if act.kind == 2:
                return act^
        if range_wake:
            act = act.merge(TrackActivity.hold_until(range_wake.value()), forward)
        return act^

    def evaluate[S: StyledStrokeSink](
        self,
        t: Float64,
        hold_end: Bool,
        parent_xform: Affine2,
        parent_opacity: Float32,
        depth: Int,
        mut sink: S,
    ):
        if (
            not self.visible
            or len(self.children) == 0
            or depth >= MAX_GROUP_DEPTH
            or not self.active_at(t, hold_end)
        ):
            return
        var opacity = parent_opacity * clamp_alpha(sample_f32_track(self.opacity, t))
        if opacity <= ALPHA_EPS:
            return
        var world = parent_xform.concat(sample_transform_track(self.transform, t).to_affine())
        if not world.is_finite():
            return
        sink.begin_group(world, opacity)
        if self.clip:
            var clip = self.clip.value().copy()
            sink.push_clip(sample_path(clip.path, t), clip.rule, world)
        if self.matte:
            var matte = self.matte.value().copy()
            sink.push_matte(matte.mode, sample_path(matte.path, t), matte.rule, world)
        for i in range(len(self.children)):
            self.children[i].evaluate(t, hold_end, world, opacity, depth + 1, sink)
        if self.matte:
            sink.pop_matte()
        if self.clip:
            sink.pop_clip()
        sink.end_group()


struct VectorNode(Copyable):
    """One node in a `VectorScene` or `VectorGroup`: exactly one of `group` or `shape` is set."""

    var group: Optional[VectorGroup]
    var shape: Optional[VectorShape]

    def __init__(out self, var group: Optional[VectorGroup], var shape: Optional[VectorShape]):
        self.group = group^
        self.shape = shape^

    @staticmethod
    def of_group(var group: VectorGroup) -> VectorNode:
        return VectorNode(Optional[VectorGroup](group^), Optional[VectorShape](None))

    @staticmethod
    def of_shape(var shape: VectorShape) -> VectorNode:
        return VectorNode(Optional[VectorGroup](None), Optional[VectorShape](shape^))

    def node_count(self, depth: Int) -> Int:
        if self.group:
            return self.group.value().node_count(depth)
        return 1

    def summary(self, depth: Int, check_constant: Bool) -> Tuple[Float32, Bool]:
        if self.group:
            return self.group.value().summary(depth, check_constant)
        var s = self.shape.value().copy()
        return (s.duration(), check_constant and s.is_constant())

    def activity_at(self, t: Float64, forward: Bool, depth: Int) -> TrackActivity:
        if self.group:
            return self.group.value().activity_at(t, forward, depth)
        return self.shape.value().activity_at(t, forward)

    def evaluate[S: StyledStrokeSink](
        self,
        t: Float64,
        hold_end: Bool,
        parent_xform: Affine2,
        parent_opacity: Float32,
        depth: Int,
        mut sink: S,
    ):
        if self.group:
            self.group.value().copy().evaluate(t, hold_end, parent_xform, parent_opacity, depth, sink)
        else:
            evaluate_shape(self.shape.value().copy(), t, parent_xform, parent_opacity, sink)


struct VectorScene(Copyable):
    """A retained, multicolour, resolution-independent animated vector scene (see module docstring)."""

    var view_box: V2
    var explicit_duration: Optional[Float32]
    var indefinite: Bool
    var nodes: List[VectorNode]

    def __init__(out self, width: Float32, height: Float32):
        """Creates an empty scene; non-finite or non-positive dimensions sanitize to `0.0`."""
        self.view_box = V2(
            width if (isfinite(width) and width > 0.0) else Float32(0.0),
            height if (isfinite(height) and height > 0.0) else Float32(0.0),
        )
        self.explicit_duration = None
        self.indefinite = False
        self.nodes = List[VectorNode]()

    def set_duration_secs(var self, seconds: Float32) -> VectorScene:
        """Explicit minimum clip duration; non-finite or negative values clear the override."""
        if isfinite(seconds) and seconds >= 0.0:
            self.explicit_duration = seconds
        else:
            self.explicit_duration = None
        return self^

    def set_indefinite(var self, indefinite: Bool) -> VectorScene:
        self.indefinite = indefinite
        return self^

    def shape(var self, var shape: VectorShape) -> VectorScene:
        self.nodes.append(VectorNode.of_shape(shape^))
        return self^

    def group(var self, var group: VectorGroup) -> VectorScene:
        self.nodes.append(VectorNode.of_group(group^))
        return self^

    def node(var self, var node: VectorNode) -> VectorScene:
        self.nodes.append(node^)
        return self^

    def node_count(self) -> Int:
        var total = 0
        for i in range(len(self.nodes)):
            total += self.nodes[i].node_count(0)
        return total

    def is_empty(self) -> Bool:
        return len(self.nodes) == 0

    def is_indefinite(self) -> Bool:
        return self.indefinite

    def summary(self) -> Tuple[Float32, Bool]:
        var duration = self.explicit_duration.or_else(0.0)
        var is_static = True
        for i in range(len(self.nodes)):
            var ns = self.nodes[i].summary(0, is_static)
            duration = max_dur(duration, ns[0])
            is_static = ns[1]
        return (duration, is_static)

    def duration(self) -> Float32:
        """Max of every visible animated track's duration and any explicit `duration_secs` override."""
        return self.summary()[0]

    def is_static(self) -> Bool:
        return self.summary()[1]

    def activity_at(self, time_secs: Float64, forward: Bool) -> TrackActivity:
        var act = TrackActivity.static_activity()
        for i in range(len(self.nodes)):
            act = act.merge(self.nodes[i].activity_at(time_secs, forward, 0), forward)
            if act.kind == 2:
                return act^
        return act^

    def normalize_time(self, time_secs: Float64, hold_end: Bool) -> Float64:
        """Clamps a timestamp honoring `hold_end` and natural `indefinite` wrapping."""
        var t = time_secs if (isfinite(time_secs) and time_secs > 0.0) else Float64(0.0)
        var dur = Float64(self.duration())
        if dur <= 0.0:
            return 0.0
        if hold_end:
            return min(t, dur)
        if self.indefinite and t >= dur:
            return t - dur * floor(t / dur)
        return t

    def evaluate_with[S: StyledStrokeSink](
        self, time_secs: Float64, hold_end: Bool, root_transform: Affine2, mut sink: S
    ):
        """Evaluates the scene at `time_secs` (with `hold_end` and root placement) into `sink`."""
        if not root_transform.is_finite():
            return
        var t = self.normalize_time(time_secs, hold_end)
        sink.begin_scene(self.view_box)
        for i in range(len(self.nodes)):
            self.nodes[i].evaluate(t, hold_end, root_transform, 1.0, 0, sink)
        sink.end_scene()

    def evaluate[S: StyledStrokeSink](self, time_secs: Float64, mut sink: S):
        self.evaluate_with(time_secs, False, Affine2.IDENTITY(), sink)

    def sample_into_at(self, time_secs: Float64, hold_end: Bool, var out: Shape) -> Shape:
        """Clears `out` (keeping its capacity) and samples the scene at `(time_secs, hold_end)`.

        Deviation: takes `out` by value and returns the populated `Shape` (Mojo has no `&mut` out-param
        that a `ShapeSink` can own; `ShapeSink.finish()` hands the buffer back).
        """
        out.clear()
        var sink = ShapeSink(out^, True)
        self.evaluate_with(time_secs, hold_end, Affine2.IDENTITY(), sink)
        return sink^.finish()

    def sample_into(self, time_secs: Float64, var out: Shape) -> Shape:
        return self.sample_into_at(time_secs, False, out^)

    def sample_shape(self, time_secs: Float64) -> Shape:
        return self.sample_into_at(time_secs, False, Shape())

    def sample_into_in(
        self, viewport: V2, time_secs: Float64, hold_end: Bool, fit: VectorFit, var out: Shape
    ) -> Shape:
        """Clears `out` and samples the scene fitted into `viewport`; empty when the fit is invalid.

        Like `sample_into_at`, takes and returns the `Shape` (see its deviation note).
        """
        out.clear()
        var root = fit.transform(self.view_box, viewport)
        if not root:
            return out^
        var sink = ShapeSink(out^, False)
        self.evaluate_with(time_secs, hold_end, root.value(), sink)
        return sink^.finish()

    def sample_shape_in(self, viewport: V2, time_secs: Float64, fit: VectorFit) -> Shape:
        return self.sample_into_in(viewport, time_secs, False, fit, Shape())
