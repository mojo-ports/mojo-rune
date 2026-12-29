# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/ui/widgets/icons_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 1 upstream test: chevron_shape_emits_distinct_cardinal_polylines_with_matching_bounds."""
from std.testing import assert_true, TestSuite
from rune.lib import Color, Shape
from rune_perf_monitor.ui.widgets.icons import ChevronDir, chevron_rtl_pair_shape, chevron_shape


def test_chevron_shape_emits_distinct_cardinal_polylines_with_matching_bounds() raises:
    var color = Color.WHITE()
    var up = chevron_shape(16.0, color, ChevronDir.Up)
    var down = chevron_shape(16.0, color, ChevronDir.Down)
    var left = chevron_shape(16.0, color, ChevronDir.Left)
    var right = chevron_shape(16.0, color, ChevronDir.Right)

    assert_true(len(up.ops) == 1)
    assert_true(len(down.ops) == 1)
    assert_true(len(left.ops) == 1)
    assert_true(len(right.ops) == 1)

    var all = List[Shape]()
    all.append(up.copy())
    all.append(down.copy())
    all.append(left.copy())
    all.append(right.copy())
    for i in range(len(all)):
        for j in range(i + 1, len(all)):
            assert_true(not (all[i] == all[j]))

    var pair_lr = chevron_rtl_pair_shape(16.0, color, ChevronDir.Left, ChevronDir.Right)
    var pair_rl = chevron_rtl_pair_shape(16.0, color, ChevronDir.Right, ChevronDir.Left)
    assert_true(len(pair_lr.ops) == 2)
    assert_true(len(pair_rl.ops) == 2)
    assert_true(not (pair_lr == pair_rl))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
