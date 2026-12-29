# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/shapes/mod.rs
# (`fill_copy_cost`, `stroke_copy_cost`, `SubtreeCost`, `add_subtree_cost`).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Copy-cost accounting for lowered shape items (shapes/mod.rs helpers).

Split out of shapes/mod.mojo so that shapes/repeater.mojo can use the same costs without an
import cycle (mod.mojo imports repeater.mojo).
"""

from rune_vector.item.mod import GEOM_AREA, GEOM_ELLIPSE, GEOM_MORPH, GEOM_PATH, GEOM_RECT
from rune_vector.lottie.shapes.retained import morph_vertex_count, path_track_vertex_count, path_vertex_count
from rune_vector.lottie.compose import gradient_heap_stop_units
from rune_vector.scene import MAX_GROUP_DEPTH, VectorGroup, VectorNode
from rune_vector.style import VectorFill, VectorStroke


struct SubtreeCost(Copyable, Movable):
    """Node, vertex and keyframe totals for one lowered repeater body (`SubtreeCost`)."""

    var nodes: Int
    var vertices: Int
    var keyframes: Int

    def __init__(out self):
        self.nodes = 0
        self.vertices = 0
        self.keyframes = 0


def fill_copy_cost(fill: VectorFill) -> Int:
    """Keyframe units charged each time a fill is copied into another shape."""
    var units = fill.opacity.key_count()
    if fill.paint.is_gradient:
        units += fill.paint.gradient.key_count() + gradient_heap_stop_units(fill.paint.gradient)
    else:
        units += fill.paint.solid.key_count()
    return units


def stroke_copy_cost(stroke: VectorStroke) -> Int:
    """Keyframe units charged each time a stroke is copied into another shape."""
    return (
        stroke.color.key_count()
        + stroke.width.key_count()
        + stroke.dash_offset.key_count()
        + stroke.trim_start.key_count()
        + stroke.trim_end.key_count()
        + stroke.trim_offset.key_count()
        + stroke.opacity.key_count()
        + len(stroke.dash_array) // 16
    )


def add_subtree_cost(nodes: List[VectorNode], depth: Int, mut cost: SubtreeCost):
    """Adds the cost of `nodes` and their descendants to `cost` (`add_subtree_cost`)."""
    if depth >= MAX_GROUP_DEPTH:
        cost.nodes += len(nodes)
        return
    for i in range(len(nodes)):
        cost.nodes += 1
        if nodes[i].group:
            var g = nodes[i].group.value().copy()
            cost.keyframes += g.transform.key_count() + g.opacity.key_count()
            if g.clip:
                var clip_path = g.clip.value().path.copy()
                cost.vertices += path_track_vertex_count(clip_path)
                cost.keyframes += clip_path.key_count()
            if g.matte:
                var matte_path = g.matte.value().path.copy()
                cost.vertices += path_track_vertex_count(matte_path)
                cost.keyframes += matte_path.key_count()
            add_subtree_cost(g.children, depth + 1, cost)
        elif nodes[i].shape:
            var s = nodes[i].shape.value().copy()
            cost.keyframes += s.transform.key_count() + s.opacity.key_count()
            var kind = s.geometry.kind
            if kind == GEOM_PATH:
                cost.vertices += path_vertex_count(s.geometry.path)
            elif kind == GEOM_MORPH:
                cost.vertices += morph_vertex_count(s.geometry.morph)
                cost.keyframes += s.geometry.morph.track.key_count()
            elif kind == GEOM_RECT:
                cost.keyframes += (
                    s.geometry.origin.key_count()
                    + s.geometry.size.key_count()
                    + s.geometry.radii.key_count()
                )
            elif kind == GEOM_ELLIPSE:
                cost.keyframes += s.geometry.center.key_count() + s.geometry.radius.key_count()
            elif kind == GEOM_AREA:
                cost.vertices += s.geometry.area.vertex_count()
            if s.fill:
                cost.keyframes += fill_copy_cost(s.fill.value().copy())
            if s.stroke:
                cost.keyframes += stroke_copy_cost(s.stroke.value().copy())
