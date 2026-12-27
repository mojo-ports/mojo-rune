# Own tests (upstream has no stage_tests.rs); behaviour mirrors FrameGate in timing/stage.rs and the gate
# cases in build_fast_tests.rs that only need the gate (epoch bump on each edge, active count).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.stage import *


def test_gate_epochs_and_active_count() raises:
    var g = GateRegistry()
    var a = g.new_gate(False)
    var b = g.new_gate(True)
    assert_true(g.any_gate_enabled())
    assert_equal(g.active, 1)
    var sa = g.state(a)
    assert_true((not sa[0]) and sa[1] == 0)
    g.set_enabled(a, True)
    assert_equal(g.active, 2)
    assert_true(g.state(a)[0] and g.state(a)[1] == 1)
    g.set_enabled(a, True)
    assert_equal(g.state(a)[1], 1)
    g.set_enabled(a, False)
    assert_true((not g.enabled(a)) and g.state(a)[1] == 2)
    g.set_enabled(a, False)
    assert_equal(g.state(a)[1], 2)
    g.release(b)
    assert_false(g.any_gate_enabled())
    assert_equal(g.background_clears, 1)
    assert_false(g.is_alive(b))
    g.release(b)
    assert_equal(g.background_clears, 1)


def test_pointer_handled_and_events() raises:
    assert_false(PointerHandled.NotHandled.is_handled())
    assert_true(PointerHandled.BuiltIn.is_handled())
    var e = WindowPointerEvent(5, Optional[Int](), "w", True, WindowPointerKind.Click, 1.5, 2.5, Optional[Int](9), "button", Optional[String](), False, PointerHandled.Handler)
    assert_true(e.is_handled() and e.kind() == WindowPointerKind.Click and e.window().value() == "w")
    var s = FrameStageEvent(1, FrameStage.Layers, StageBoundary.End, "", False, Optional[Int](3))
    assert_false(Bool(s.window()))
    assert_equal(s.seq().value(), 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
