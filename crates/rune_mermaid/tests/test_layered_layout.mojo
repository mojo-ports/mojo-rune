# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/layout/layered_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""First half of the layered layout tests: the tests that go through the public `layout` entry
point only. The tests that reach into `along`, `ranking`, `order`, `loops` and `Csr` wait for
those modules in later parts of step 152."""
from std.testing import TestSuite, assert_true, assert_equal
from rune_mermaid.canvas.cut import Point, Rect
from rune_mermaid.layout.layered import GCluster, GEdge, Graph, NO_CLUSTER, Spacing
from rune_mermaid.layout.layered.mod import layout


def _spacing() -> Spacing:
    return Spacing(30.0, 40.0, 10.0)


def _graph(n: Int, pairs: List[Int]) -> Graph:
    """`n` nodes of 60 by 30 and one edge per consecutive pair in `pairs`."""
    var sizes = List[Point]()
    var node_cluster = List[Int]()
    for _ in range(n):
        sizes.append(Point(60.0, 30.0))
        node_cluster.append(NO_CLUSTER)
    var edges = List[GEdge]()
    var i = 0
    while i + 1 < len(pairs):
        edges.append(GEdge(pairs[i], pairs[i + 1], False, Point(0.0, 0.0), 1, False, False, False))
        i += 2
    return Graph(sizes^, edges^, node_cluster^, List[GCluster](), False, False, False)


def _free_cluster() -> GCluster:
    return GCluster(NO_CLUSTER, Point(0.0, 16.0), Point(0.0, 0.0))


def _inside(c: Point, b: Rect) -> Bool:
    return c[0] > b[0] and c[0] < b[2] and c[1] > b[1] and c[1] < b[3]


def _apart(a: Rect, b: Rect) -> Bool:
    return a[2] <= b[0] or b[2] <= a[0] or a[3] <= b[1] or b[3] <= a[1]


def test_a_chain_goes_down_in_a_straight_line() raises:
    var p = layout(_graph(3, [0, 1, 1, 2]), _spacing())
    assert_true(p.ok)
    assert_true(p.placed.centers[0][1] < p.placed.centers[1][1])
    assert_true(p.placed.centers[1][1] < p.placed.centers[2][1])
    assert_true(abs(p.placed.centers[0][0] - p.placed.centers[2][0]) < 0.5)
    assert_equal(p.placed.centers[1][1] - p.placed.centers[0][1], 30.0 + 40.0)


def test_a_fork_spreads_children_without_overlap_and_centres_the_parent() raises:
    var p = layout(_graph(3, [0, 1, 0, 2]), _spacing())
    assert_true(p.ok)
    var a = p.placed.centers[1]
    var b = p.placed.centers[2]
    assert_equal(a[1], b[1])
    assert_true(abs(a[0] - b[0]) >= 90.0 - 0.01)
    assert_true(abs(p.placed.centers[0][0] - (a[0] + b[0]) / 2.0) < 1.0)


def test_cycles_and_self_loops_lay_out() raises:
    var p = layout(_graph(3, [0, 1, 1, 2, 2, 0, 1, 1]), _spacing())
    assert_true(p.ok)
    assert_equal(len(p.placed.paths), 4)
    var back = p.placed.paths[2].copy()
    var first = back[0]
    var last = back[len(back) - 1]
    # A reversed edge still runs from its source.
    assert_true(first[0] == p.placed.centers[2][0] and first[1] == p.placed.centers[2][1])
    assert_true(last[0] == p.placed.centers[0][0] and last[1] == p.placed.centers[0][1])
    for i in range(len(p.placed.centers)):
        assert_true(p.placed.centers[i][0] == p.placed.centers[i][0])
        assert_true(p.placed.centers[i][1] == p.placed.centers[i][1])


def test_sibling_clusters_never_overlap_across_layers() raises:
    var g = _graph(7, [0, 1, 2, 3, 2, 4, 0, 2, 3, 5, 4, 5, 4, 6])
    g.clusters.append(GCluster(NO_CLUSTER, Point(0.0, 16.0), Point(0.0, 0.0)))
    g.clusters.append(GCluster(NO_CLUSTER, Point(0.0, 16.0), Point(0.0, 0.0)))
    g.node_cluster = [0, 0, 1, 1, 1, NO_CLUSTER, NO_CLUSTER]
    var p = layout(g, _spacing())
    assert_true(p.ok)
    var a = p.placed.clusters[0]
    var b = p.placed.clusters[1]
    assert_true(_apart(a, b))
    for v in range(5, 7):
        var c = p.placed.centers[v]
        assert_true(not _inside(c, a) and not _inside(c, b))


def test_interleaved_subgraphs_keep_one_order_and_never_overlap() raises:
    var pairs: List[Int] = [
        2, 3, 3, 6, 8, 9, 9, 10, 9, 6, 6, 7, 5, 7, 4, 7, 10, 11, 6, 11, 10, 12, 10, 13,
        12, 14, 13, 14, 14, 15, 14, 16, 15, 17, 16, 17, 6, 17, 5, 17, 17, 18, 18, 19,
    ]
    var g = _graph(24, pairs)
    for _ in range(5):
        g.clusters.append(_free_cluster())
    var membership = List[Int]()
    for v in range(24):
        if v <= 1:
            membership.append(0)
        elif v <= 7:
            membership.append(1)
        elif v <= 11:
            membership.append(2)
        elif v <= 19:
            membership.append(3)
        else:
            membership.append(4)
    g.node_cluster = membership^
    var p = layout(g, _spacing())
    assert_true(p.ok)
    for a in range(5):
        for b in range(a + 1, 5):
            assert_true(_apart(p.placed.clusters[a], p.placed.clusters[b]))


def test_clusters_stay_contiguous_and_contain_their_members() raises:
    var g = _graph(4, [0, 1, 0, 2, 0, 3])
    g.clusters.append(_free_cluster())
    g.node_cluster[1] = 0
    g.node_cluster[3] = 0
    var p = layout(g, _spacing())
    assert_true(p.ok)
    var b = p.placed.clusters[0]
    for v in [1, 3]:
        var c = p.placed.centers[v]
        assert_true(c[0] - 30.0 >= b[0] and c[0] + 30.0 <= b[2] and c[1] - 15.0 >= b[1] + 16.0)
    var c2 = p.placed.centers[2]
    assert_true(c2[0] + 30.0 <= b[0] or c2[0] - 30.0 >= b[2])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
