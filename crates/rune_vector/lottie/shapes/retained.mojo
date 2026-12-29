# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/shapes/retained.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Retained CPU byte estimates for lowered Lottie `VectorNode` trees (78.9).

Ported: `estimate_nodes_bytes` and its helpers `track_heap_bytes`, `gradient_heap_bytes`,
`path_vertex_count` and `path_track_vertex_count` (anim.rs, 78.7 function ported here so the
estimate does not wait on it), `morph_vertex_count` (the json-only `MorphPath::vertex_count` and
`key_count`, morph.rs), and `area_retained_bytes` / `area_ptr_id` (the json-only `Area::retained_bytes`
and `Area::ptr_id`, area.rs).

Deviations, all on purpose:
- `std::mem::size_of` is replaced by the explicit size table below. Mojo 1.3 has no `size_of` for
  these generic or enum types. Each entry is a 64-bit field-layout sum (field sizes, alignment and
  padding, with `TrackEasing` taken as 24 bytes). The table values are estimates and were not
  measured against rustc, so the byte totals are approximate, as the Rust estimate itself is.
- `Area` is a value type with no `Arc`. Copies do not share one buffer, so the `ptr_id` dedup of
  shared areas never fires; each area is counted where it appears. This over-counts only when one
  area object appears in several shapes. The identity used is the address of its triangle buffer.
- `VectorPaint` is one struct with an `is_gradient` flag, not a Rust enum. Only the selected track
  is counted, as in the Rust match.
"""

from rune_shape.path import Path
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient
from rune_vector.item.mod import (
    GEOM_AREA,
    GEOM_ELLIPSE,
    GEOM_MORPH,
    GEOM_PATH,
    GEOM_RECT,
)
from rune_vector.morph.mod import MorphPath
from rune_vector.scene import MAX_GROUP_DEPTH, VectorGroup, VectorNode
from rune_vector.track import Track


# ---- Size table (64-bit Rust layout; see the module docstring) ----------------------------------
# Field sizes: f32 4, [f32; 2] 8, [f32; 4] 16, Color 16, (f32, Color) 20, Transform2D 36,
# Vec<Subpath> 24, TrackEasing 24 (align 8). A TrackKey<T> is easing 24 + time 4 + value, rounded
# up to 8. Gradient and VectorNode are rough field sums.

comptime SIZE_F32: Int = 4
comptime SIZE_F32_COLOR_PAIR: Int = 20  # (f32, Color), align 4
comptime SIZE_VECTOR_NODE: Int = 512  # VectorGroup or VectorShape, approximate field sum
comptime SIZE_AREA_INNER: Int = 128  # rune_shape Area::Inner header, approximate
comptime SIZE_TRIANGLE: Int = 16  # one triangle record, approximate
comptime SIZE_STROKE_DASH: Int = 4  # f32
comptime SIZE_V2: Int = 8  # [f32; 2], one flattened point
comptime RETAINED_POINT_BYTES: Int = 16  # bytes per clip or matte vertex, as retained.rs counts

comptime SIZE_KEY_F32: Int = 32  # TrackKey<f32>
comptime SIZE_KEY_COLOR: Int = 48  # TrackKey<Color>
comptime SIZE_KEY_V2: Int = 40  # TrackKey<[f32; 2]>
comptime SIZE_KEY_V4: Int = 48  # TrackKey<[f32; 4]>
comptime SIZE_KEY_TRANSFORM2D: Int = 64  # TrackKey<Transform2D>
comptime SIZE_KEY_PATH: Int = 56  # TrackKey<Path>
comptime SIZE_KEY_GRADIENT: Int = 104  # TrackKey<Gradient>, approximate


# ---- Path and Area helpers ----------------------------------------------------------------------


def path_vertex_count(path: Path) -> Int:
    """Counts flattened vertices owned by a single `Path` (anim.rs `path_vertex_count`)."""
    var n = 0
    for i in range(len(path.subpaths)):
        n += len(path.subpaths[i].points)
    return n


def path_track_vertex_count(track: Track[Path]) -> Int:
    """Counts flattened vertices across all keyframes, or the constant pose (anim.rs)."""
    if track.const_value:
        return path_vertex_count(track.const_value.value())
    var n = 0
    for i in range(len(track.keys)):
        n += path_vertex_count(track.keys[i].value)
    return n


def area_retained_bytes(area: Area) -> Int:
    """Approximate owned bytes of an `Area`: header, point and range buffers, vertices, triangles."""
    return (
        SIZE_AREA_INNER
        + len(area.pts) * SIZE_V2
        + len(area.ends) * SIZE_F32
        + len(area.verts) * SIZE_V2
        + len(area.tris) * SIZE_TRIANGLE
    )


def area_ptr_id(area: Area) -> Int:
    """Identity of an area's triangle buffer (Rust `Arc::as_ptr`). Copies do not share it."""
    return Int(area.tris.unsafe_ptr())


# ---- Track helpers -------------------------------------------------------------------------------


def track_heap_bytes[T: Copyable & Deinitable](track: Track[T], key_bytes: Int) -> Int:
    """Heap bytes of a keyframed track: all keys but the head, at the key size. Constant is 0."""
    if track.const_value:
        return 0
    var extra = len(track.keys) - 1
    if extra < 0:
        extra = 0
    return extra * key_bytes


def stop_bytes(n: Int) -> Int:
    """Heap bytes of a gradient with `n` stops; two or fewer stops are stored inline."""
    if n > 2:
        return n * SIZE_F32_COLOR_PAIR
    return 0


def gradient_heap_bytes(track: Track[Gradient]) -> Int:
    """Heap bytes of a gradient track: its key buffer plus the stops of every key."""
    if track.const_value:
        return stop_bytes(len(track.const_value.value().positions))
    var stops = 0
    for i in range(len(track.keys)):
        stops += stop_bytes(len(track.keys[i].value.positions))
    return track_heap_bytes(track, SIZE_KEY_GRADIENT) + stops


def morph_vertex_count(morph: MorphPath) -> Int:
    """Flattened vertices of a morph track plus its aligned segment rings (morph.rs `vertex_count`)."""
    var track_verts = 0
    if morph.track.const_value:
        track_verts = path_vertex_count(morph.track.const_value.value())
    else:
        for i in range(len(morph.track.keys)):
            track_verts += path_vertex_count(morph.track.keys[i].value)
    var seg_verts = 0
    for s in range(len(morph.segments)):
        for j in range(len(morph.segments[s].aligned)):
            seg_verts += len(morph.segments[s].aligned[j].from_pts) + len(morph.segments[s].aligned[j].to_pts)
    return track_verts + seg_verts


# ---- Tree walk -----------------------------------------------------------------------------------


def estimate_nodes_bytes(nodes: List[VectorNode], depth: Int) -> Int:
    """Estimates retained CPU bytes across lowered `VectorNode` trees (retained.rs
    `estimate_nodes_bytes`). Areas are deduplicated by `area_ptr_id`."""
    var seen = List[Int]()
    return _estimate_inner(nodes, depth, seen)


def _seen_insert(mut seen: List[Int], id: Int) -> Bool:
    """Inserts `id`; returns False when it was already present (HashSet::insert semantics)."""
    for i in range(len(seen)):
        if seen[i] == id:
            return False
    seen.append(id)
    return True


def _estimate_inner(nodes: List[VectorNode], depth: Int, mut seen: List[Int]) -> Int:
    var total = len(nodes) * SIZE_VECTOR_NODE
    if depth >= MAX_GROUP_DEPTH:
        return total
    for n in range(len(nodes)):
        if nodes[n].group:
            total += _group_bytes(nodes[n].group.value(), depth, seen)
        elif nodes[n].shape:
            total += _shape_bytes(nodes[n], seen)
    return total


def _group_bytes(g: VectorGroup, depth: Int, mut seen: List[Int]) -> Int:
    var total = 0
    if g.name:
        total += g.name.value().byte_length()
    total += track_heap_bytes(g.transform, SIZE_KEY_TRANSFORM2D)
    total += track_heap_bytes(g.opacity, SIZE_KEY_F32)
    if g.clip:
        var clip_path = g.clip.value().path.copy()
        total += track_heap_bytes(clip_path, SIZE_KEY_PATH)
        total += path_track_vertex_count(clip_path) * RETAINED_POINT_BYTES
    if g.matte:
        var matte_path = g.matte.value().path.copy()
        total += track_heap_bytes(matte_path, SIZE_KEY_PATH)
        total += path_track_vertex_count(matte_path) * RETAINED_POINT_BYTES
    total += _estimate_inner(g.children, depth + 1, seen)
    return total


def _shape_bytes(node: VectorNode, mut seen: List[Int]) -> Int:
    ref s = node.shape.value()
    var total = 0
    if s.name:
        total += s.name.value().byte_length()
    total += track_heap_bytes(s.transform, SIZE_KEY_TRANSFORM2D)
    total += track_heap_bytes(s.opacity, SIZE_KEY_F32)

    ref geom = s.geometry
    if geom.kind == GEOM_PATH:
        total += path_vertex_count(geom.path) * RETAINED_POINT_BYTES
    elif geom.kind == GEOM_MORPH:
        total += morph_vertex_count(geom.morph) * RETAINED_POINT_BYTES
        total += len(geom.morph.track.keys) * SIZE_KEY_PATH
    elif geom.kind == GEOM_RECT:
        total += track_heap_bytes(geom.origin, SIZE_KEY_V2)
        total += track_heap_bytes(geom.size, SIZE_KEY_V2)
        total += track_heap_bytes(geom.radii, SIZE_KEY_V4)
    elif geom.kind == GEOM_ELLIPSE:
        total += track_heap_bytes(geom.center, SIZE_KEY_V2)
        total += track_heap_bytes(geom.radius, SIZE_KEY_V2)
    elif geom.kind == GEOM_AREA:
        if _seen_insert(seen, area_ptr_id(geom.area)):
            total += area_retained_bytes(geom.area)

    if s.fill:
        var fill = s.fill.value().copy()
        total += track_heap_bytes(fill.opacity, SIZE_KEY_F32)
        if fill.paint.is_gradient:
            total += gradient_heap_bytes(fill.paint.gradient)
        else:
            total += track_heap_bytes(fill.paint.solid, SIZE_KEY_COLOR)

    if s.stroke:
        var stroke = s.stroke.value().copy()
        total += len(stroke.dash_array) * SIZE_STROKE_DASH
        total += track_heap_bytes(stroke.color, SIZE_KEY_COLOR)
        total += track_heap_bytes(stroke.width, SIZE_KEY_F32)
        total += track_heap_bytes(stroke.dash_offset, SIZE_KEY_F32)
        total += track_heap_bytes(stroke.trim_start, SIZE_KEY_F32)
        total += track_heap_bytes(stroke.trim_end, SIZE_KEY_F32)
        total += track_heap_bytes(stroke.trim_offset, SIZE_KEY_F32)
        total += track_heap_bytes(stroke.opacity, SIZE_KEY_F32)
    return total
