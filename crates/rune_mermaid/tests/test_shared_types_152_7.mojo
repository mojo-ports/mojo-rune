# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src (shared types of step 152.7)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_core.tok import TextStyle
from rune_mermaid.canvas.cut import Rect
from rune_mermaid.canvas.measure import Measured
from rune_mermaid.canvas.model import F2, Code
from rune_mermaid.shared_types_152_7 import (
    Edge, FanEnd, PORT_GAP, Regions, bold, departure, label_box, spread, title_box,
)


def test_label_box_adds_padding_to_the_measured_size() raises:
    var m = Measured(String("x"), F2(30.0, 10.0), False, Code())
    assert_equal(label_box(m), F2(42.0, 16.0))


def test_title_box_pads_four_points_about_the_text() raises:
    var m = Measured(String("Title"), F2(30.0, 40.0), False, Code())
    assert_equal(title_box(m, F2(10.0, 20.0)), Rect(6.0, 16.0, 44.0, 64.0))


def test_bold_sets_weight_600_and_keeps_the_rest() raises:
    var f = TextStyle(13.0, 400.0)
    var b = bold(f)
    assert_equal(b.weight, 600.0)
    assert_equal(b.size, 13.0)


def test_departure_takes_the_first_anchor_that_leaves_the_port() raises:
    var anchors: List[F2] = [F2(0.0, 0.0), F2(0.2, 10.0), F2(5.0, 20.0)]
    assert_equal(departure(anchors, True), F2(5.0, 20.0))
    var back: List[F2] = [F2(5.0, 0.0), F2(0.0, 10.0), F2(0.1, 20.0)]
    assert_equal(departure(back, False), F2(5.0, 20.0))


def test_departure_falls_back_to_the_far_anchor_when_straight() raises:
    var anchors: List[F2] = [F2(3.0, 0.0), F2(3.0, 7.0), F2(3.0, 9.0)]
    assert_equal(departure(anchors, True), F2(3.0, 9.0))


def test_a_lone_end_keeps_its_port() raises:
    var group = List[FanEnd]()
    group.append(FanEnd(0, -1, 50.0, F2(0.0, 10.0), 0, 0))
    var xs = spread(group, 50.0, 10.0)
    assert_equal(len(xs), 1)
    assert_equal(xs[0], 50.0)


def test_close_ends_spread_by_departure_slope() raises:
    var group = List[FanEnd]()
    group.append(FanEnd(0, 1, 50.0, F2(45.0, 10.0), 0, 0))
    group.append(FanEnd(0, 1, 50.0 + 2.0, F2(60.0, 10.0), 1, 0))
    var xs = spread(group, 51.0, 20.0)
    assert_equal(xs[0], 51.0 - PORT_GAP / 2.0)
    assert_equal(xs[1], 51.0 + PORT_GAP / 2.0)


def test_regions_store_outlines_and_their_boxes() raises:
    var r = Regions()
    var outline: List[F2] = [F2(0.0, 0.0), F2(4.0, 2.0)]
    r.set(0, outline)
    r.set(2, List[F2]())
    assert_equal(len(r), 3)
    var got = r.slice(0)
    assert_equal(len(got), 2)
    assert_equal(got[1], F2(4.0, 2.0))
    var b = r.bounds(0)
    assert_equal(b[0], F2(0.0, 0.0))
    assert_equal(b[1], F2(4.0, 2.0))
    var missing = r.get(5)
    assert_false(Bool(missing))


def test_an_edge_starts_with_no_label_or_cluster() raises:
    var e = Edge(0, 1, 0, 1, 1, 1)
    assert_false(Bool(e.label))
    assert_false(Bool(e.on_cluster_start))
    assert_true(e.minlen == 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
