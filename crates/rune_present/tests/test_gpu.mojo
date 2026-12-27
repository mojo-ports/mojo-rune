# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/gpu_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.gpu import *


def test_damage_whole_reasons_classifies_all_known_reasons_and_deltas() raises:
    var r = DamageWholeReasons()
    var a: List[String] = [
        "most of it changed", "many changed", "reordered", "surface forces whole", "legacy intel dx12",
        "dx12 warp", "discrete gpu", "whole frames", "not in place", "alpha", "compositor",
        "translucent clear", "drag resize sync", "kept behind", "no previous frame", "a new swap chain",
        "first", "size", "clear", "no copy or blit", "empty", "glyph atlas", "glyph atlas reset",
        "glyph atlas fill", "fade stops", "image", "retained pose", "retained pose arm",
        "layer", "backdrop blur", "effect", "surface", "damage gate", "apple tbdr area", "apple tbdr size",
        "low fill rate uma area", "new size, colour or swap chain", "scroll", "scroll blit", "unfocused", "whole",
    ]
    for i in range(len(a)):
        r.record_reason(a[i])
    assert_equal(r.most_changed, 2)
    assert_equal(r.many_changed, 1)
    assert_equal(r.reordered, 1)
    assert_equal(r.layer_or_effect, 4)
    assert_equal(r.surface_forces_whole, 9)
    assert_equal(r.kept_behind_or_init, 9)
    assert_equal(r.glyph_atlas, 4)
    assert_equal(r.image, 1)
    assert_equal(r.retained_pose, 2)
    assert_equal(r.unfocused_gate, 1)
    assert_equal(r.damage_gate, 1)
    assert_equal(r.tbdr_area, 1)
    assert_equal(r.tbdr_size, 1)
    assert_equal(r.scroll_fallback, 2)
    assert_equal(r.drag_resize, 1)
    assert_equal(r.other, 1)
    assert_equal(r.total(), 41)
    var nxt = r
    nxt.record_reason("most of it changed")
    nxt.record_reason("many changed")
    nxt.record_reason("unfocused")
    nxt.record_reason("drag resize sync")
    var d = nxt.checked_delta_since(r).value()
    assert_equal(d.most_changed, 1)
    assert_equal(d.many_changed, 1)
    assert_equal(d.unfocused_gate, 1)
    assert_equal(d.drag_resize, 1)
    assert_equal(d.total(), 4)
    assert_false(Bool(r.checked_delta_since(nxt)))


def test_damage_whole_reasons_splits_gate_tbdr_scroll_and_drag_buckets() raises:
    var r = DamageWholeReasons()
    r.record_reason("apple tbdr area")
    assert_equal(r.tbdr_area, 1)
    assert_equal(r.most_changed, 0)
    assert_equal(r.surface_forces_whole, 0)
    r.record_reason("low fill rate uma area")
    assert_equal(r.most_changed, 1)
    assert_equal(r.tbdr_area, 1)
    r.record_reason("apple tbdr size")
    assert_equal(r.tbdr_size, 1)
    assert_equal(r.surface_forces_whole, 0)
    r.record_reason("unfocused")
    assert_equal(r.unfocused_gate, 1)
    assert_equal(r.kept_behind_or_init, 0)
    r.record_reason("damage gate")
    r.record_reason("scroll")
    r.record_reason("scroll blit")
    r.record_reason("drag resize sync")
    assert_equal(r.damage_gate, 1)
    assert_equal(r.scroll_fallback, 2)
    assert_equal(r.drag_resize, 1)
    assert_equal(r.total(), 8)
    r.record_reason("whole present")
    assert_equal(r.kept_behind_or_init, 0)
    assert_equal(r.other, 1)
    assert_equal(r.total(), 9)


def test_damage_snapshot_tracks_producer_isolation_and_monotonic_deltas() raises:
    var a = DamageFastPathSnapshot().with_producer(10)
    a.record_frame(12, Optional[String]())
    a.record_frame(100, Optional[String]("most of it changed"))
    assert_equal(a.partial_frames, 1)
    assert_equal(a.whole_frames, 1)
    assert_equal(a.total_frames(), 2)
    assert_equal(a.damage_pct_sum, 112)
    var a2 = a
    a2.record_frame(8, Optional[String]())
    a2.record_frame(150, Optional[String]("surface forces whole"))
    var d = a2.checked_delta_since(a).value()
    assert_equal(d.partial_frames, 1)
    assert_equal(d.whole_frames, 1)
    assert_equal(d.damage_pct_sum, 108)
    assert_equal(d.whole_reasons.surface_forces_whole, 1)
    var b = DamageFastPathSnapshot().with_producer(11)
    assert_false(Bool(b.checked_delta_since(a)))


def q(*v: Int) -> List[Int]:
    var l = List[Int]()
    for x in v:
        l.append(x)
    return l^


def test_damage_area_pct_handles_empty_zero_clamping_and_full_coverage() raises:
    assert_equal(damage_area_pct(List[Int](), 1000, 1000), 0)
    assert_equal(damage_area_pct(q(0, 0, 100, 100), 0, 1000), 0)
    assert_equal(damage_area_pct(q(0, 0, 1000, 1000), 1000, 1000), 100)
    assert_equal(damage_area_pct(q(0, 0, 500, 500), 1000, 1000), 25)
    assert_equal(damage_area_pct(q(0, 0, 500, 500, 500, 500, 1000, 1000), 1000, 1000), 50)
    assert_equal(damage_area_pct(q(-50, -50, 2000, 2000), 1000, 1000), 100)
    assert_equal(damage_area_pct(q(0, 0, 1, 1), 1000, 1000), 1)
    assert_equal(damage_area_pct(q(200, 200, 100, 100), 1000, 1000), 0)
    var stats = FrameGpuStats.new(Optional[Int](420), 12, 2, 180, Optional[String]())
    assert_equal(stats.damage_pct, 100)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
