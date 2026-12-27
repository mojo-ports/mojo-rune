# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/scope.rs (mod tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: stage_scope_g0_restores_outer_and_hooks_on_panic_unwind (catch_unwind / panic unwinding): the Mojo
# scope g0s are explicit calls with no unwind, so there is no panic path to test. Its non-panic checks (outer
# restored, hooks reusable) are covered by the nested checks below.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.scope import *
from rune_present.scope_state import Timing, HostSlot
from rune_present.stage import FrameStage, StageBoundary, FrameStageEvent


def stage_name(s: FrameStage) -> String:
    if s == FrameStage.Redraw:
        return "Redraw"
    if s == FrameStage.A11y:
        return "A11y"
    return "other"


def stage_log(t: Timing, h: Int) -> List[String]:
    """One line per event: `stage/boundary/seq`, as the Rust test's tuples."""
    var out = List[String]()
    for ev in t.hosts[h].stage_log:
        var seq = String("None")
        if ev.seq():
            seq = String(ev.seq().value())
        var b = String("B") if ev.boundary() == StageBoundary.Begin else String("E")
        out.append(stage_name(ev.stage()) + "/" + b + "/" + seq)
    return out^


def test_stage_scope_guard_unnested_and_nested_restore_hooks() raises:
    var t = Timing()
    var win_a = Optional[String](String("a"))
    var win_b = Optional[String](String("b"))
    var a = host_new(t, True, -1, False, -1, False, False, win_a)
    var b = host_new(t, True, -1, False, -1, False, False, win_b)

    var idle = scope_stages(t, -1, Optional[Int]())
    assert_false(idle.has_inner)
    assert_false(active(t))

    # Unnested scope keeps prev == None and returns its hook on exit.
    var g0 = scope_stages(t, a, Optional[Int](1))
    assert_true(active(t))
    assert_false(Bool(g0.prev))
    var s1 = stage_enter(t, FrameStage.Redraw)
    stage_end(t, s1)
    scope_exit(t, g0)
    assert_false(active(t))

    # Same-window (None -> Some(2)) and cross-window nesting restore outer sinks in order.
    var outer = scope_stages(t, a, Optional[Int]())
    assert_false(Bool(outer.prev))
    var inner = scope_stages(t, a, Optional[Int](2))
    assert_true(Bool(inner.prev))
    var cross = scope_stages(t, b, Optional[Int](3))
    assert_true(Bool(cross.prev))
    var s_cross = stage_enter(t, FrameStage.A11y)
    stage_end(t, s_cross)
    scope_exit(t, cross)
    var s_inner = stage_enter(t, FrameStage.Redraw)
    stage_end(t, s_inner)
    scope_exit(t, inner)
    var s_outer = stage_enter(t, FrameStage.A11y)
    stage_end(t, s_outer)
    scope_exit(t, outer)
    assert_false(active(t))
    assert_false(obs_active(t))

    assert_equal(
        stage_log(t, a),
        [
            "Redraw/B/1", "Redraw/E/1",
            "Redraw/B/2", "Redraw/E/2",
            "A11y/B/None", "A11y/E/None",
        ],
    )
    assert_equal(stage_log(t, b), ["A11y/B/3", "A11y/E/3"])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
