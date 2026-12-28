# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/view.rs (region_at)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_knobs.view import Rect, region_at


def test_region_at_picks_smallest_hit() raises:
    var names = List[String]()
    names.append("panel")
    names.append("head")
    var rects = List[Rect]()
    rects.append(Rect(0.0, 0.0, 100.0, 100.0))
    rects.append(Rect(10.0, 10.0, 20.0, 10.0))
    assert_equal(region_at(names, rects, 15.0, 12.0), "head")
    assert_equal(region_at(names, rects, 80.0, 80.0), "panel")


def test_region_at_edges_and_miss() raises:
    var names = List[String]()
    names.append("a")
    var rects = List[Rect]()
    rects.append(Rect(0.0, 0.0, 10.0, 10.0))
    # Left and top edges are inside; right and bottom edges are outside.
    assert_equal(region_at(names, rects, 0.0, 0.0), "a")
    assert_equal(region_at(names, rects, 10.0, 5.0), "")
    assert_equal(region_at(names, rects, 5.0, 10.0), "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
