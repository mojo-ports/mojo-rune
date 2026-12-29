# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/shapes/retained.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Helper checks for `lottie/shapes/retained.mojo` `estimate_nodes_bytes` (78.9 owner, 78.8 unblock).

Not upstream tests: the upstream budget tests build LottieAnimation from JSON (needs the layer stage,
78.11), so they are not counted. Expected totals use the documented estimate table in
`retained.mojo` (SIZE_* constants), not Mojo `size_of`.

Run from the repo root: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_lottie_retained.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true

from rune_core.color import Color
from rune_shape.path import Path, Subpath
from rune_shape.shape_gradient import Gradient
from rune_vector.item.mod import VectorShape
from rune_vector.lottie.shapes.retained import (
    RETAINED_POINT_BYTES,
    SIZE_F32_COLOR_PAIR,
    SIZE_VECTOR_NODE,
    estimate_nodes_bytes,
)
from rune_vector.scene import VectorGroup, VectorNode
from rune_vector.style import VectorFill
from rune_vector.track import Track

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]


def _triangle() -> Path:
    var sp = Subpath()
    sp.points.append(V2(0.0, 0.0))
    sp.points.append(V2(10.0, 0.0))
    sp.points.append(V2(0.0, 10.0))
    sp.closed = True
    var p = Path()
    p.subpaths.append(sp^)
    return p^


def _nodes_of_one(var shape: VectorShape) -> List[VectorNode]:
    var out = List[VectorNode]()
    out.append(VectorNode.of_shape(shape^))
    return out^


def test_empty_is_zero() raises:
    assert_equal(estimate_nodes_bytes(List[VectorNode](), 0), 0)


def test_node_slots_only_for_bare_rect() raises:
    # A bare constant rect shape: one node slot, no name, no heap tracks.
    var shape = VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0))
    var nodes = _nodes_of_one(shape^)
    assert_equal(estimate_nodes_bytes(nodes, 0), SIZE_VECTOR_NODE)


def test_path_vertices_and_name_counted() raises:
    var shape = VectorShape.path(_triangle()).set_name("tri")
    var nodes = _nodes_of_one(shape^)
    # name "tri" is 3 UTF-8 bytes
    var expected = SIZE_VECTOR_NODE + 3 * RETAINED_POINT_BYTES + 3
    assert_equal(estimate_nodes_bytes(nodes, 0), expected)


def test_gradient_stops_counted_above_two() raises:
    # 3 stops heap-allocate in upstream (inline up to 2): 3 * (f32, Color) estimate.
    var positions = List[Float32]()
    positions.append(0.0)
    positions.append(0.5)
    positions.append(1.0)
    var colors = List[Color]()
    colors.append(Color.BLACK())
    colors.append(Color.BLACK())
    colors.append(Color.BLACK())
    var g = Gradient.linear_angle(0.0, positions, colors)
    var shape = VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0)).set_fill(
        VectorFill.gradient(Track[Gradient].constant(g^))
    )
    var nodes = _nodes_of_one(shape^)
    var expected = SIZE_VECTOR_NODE + 3 * SIZE_F32_COLOR_PAIR
    assert_equal(estimate_nodes_bytes(nodes, 0), expected)


def test_group_children_recursed() raises:
    var inner = VectorShape.path(_triangle())
    var group = VectorGroup()
    group.children.append(VectorNode.of_shape(inner^))
    var outer = List[VectorNode]()
    outer.append(VectorNode.of_group(group^))
    # Outer slot + child slot (depth 1 counts `children.len()` slots) + child path vertices.
    var expected = 2 * SIZE_VECTOR_NODE + 3 * RETAINED_POINT_BYTES
    assert_equal(estimate_nodes_bytes(outer, 0), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
