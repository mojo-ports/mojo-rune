# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/runtime_pods/native_view.rs,
# runtime_pods/frame.rs, runtime_pods/motion_gate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the part 89.20 runtime_pods ports. Upstream has no tests for these files; the checks
cover the ported behaviour of the focus state machine, InlineU64s and the motion gate PODs."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_core.color import Color
from rune_el.runtime_pods.frame import InlineU64s
from rune_el.runtime_pods.motion_gate import (
    C_FILL,
    C_BORDER,
    S_BORDER,
    Paint,
    ScrollSample,
    at_once,
)
from rune_el.runtime_pods.native_view import (
    FocusDir,
    NativeViewDraw,
    NativeViewFocus,
    NativeViewId,
    NativeViewPlacement,
    NativeViewWeak,
    ResponderCommand,
)
from rune_motion.props import NodeId


def test_native_view_weak_and_draw_points() raises:
    var w = NativeViewWeak(NativeViewId(5), True)
    assert_equal(w.upgrade().value().get(), 5)
    var dead = NativeViewWeak(NativeViewId(5), False)
    assert_false(dead.upgrade().__bool__())
    var occ = List[Float32]()
    var d = NativeViewDraw[Float32](
        NodeId(3),
        NativeViewId(5),
        SIMD[DType.float32, 4](10.0, 20.0, 200.0, 100.0),
        Optional[SIMD[DType.float32, 4]](SIMD[DType.float32, 4](0.0, 0.0, 100.0, 100.0)),
        8.0,
        False,
        1.0,
        NativeViewPlacement.Above,
        False,
        True,
        occ^,
        w,
        Optional[Int](None),
    )
    var p = d.points(2.0)
    assert_equal(p[0][0], 5.0)
    assert_equal(p[0][2], 100.0)
    assert_equal(p[1].value()[2], 50.0)
    assert_equal(p[2], 4.0)
    assert_equal(d.id.v, 3)


def test_focus_enter_entered_and_reclaim() raises:
    var f = NativeViewFocus()
    var v = NativeViewId(7)
    f.set_next_entry_dir(FocusDir.Backward)
    f.reconcile(Optional[NativeViewId](v), True, False)
    assert_true(f.owner_hosted_view().__bool__())
    assert_false(f.owner_confirmed())
    assert_false(f.suppresses_default_ring(v))
    var cmd = f.take_command()
    assert_true(cmd.__bool__())
    match cmd.value():
        case ResponderCommand.Enter(view, dir, seq):
            assert_equal(view.get(), 7)
            assert_true(dir.is_backward())
            assert_equal(seq, 1)
        case _:
            raise Error("expected Enter")
    assert_false(f.take_command().__bool__())
    assert_false(f.on_entered(v, 99))  # stale seq
    assert_true(f.on_entered(v, 1))
    assert_true(f.suppresses_default_ring(v))
    assert_false(f.on_entered(v, 1))  # already confirmed
    f.reconcile(Optional[NativeViewId](None), True, False)
    assert_false(f.owner_hosted_view().__bool__())
    var back = f.take_command()
    match back.value():
        case ResponderCommand.Reclaim(view):
            assert_equal(view.value().get(), 7)
        case _:
            raise Error("expected Reclaim")


def test_focus_refused_and_click_in() raises:
    var f = NativeViewFocus()
    var v = NativeViewId(3)
    f.reconcile(Optional[NativeViewId](v), True, False)
    var seq = f.seq
    assert_true(f.on_refused(v, seq))
    assert_false(f.owner_hosted_view().__bool__())
    f.on_clicked_in(NativeViewId(4))
    assert_true(f.suppresses_default_ring(NativeViewId(4)))
    assert_false(f.take_command().__bool__())
    assert_true(f.accepts_tab_out(NativeViewId(4), Optional[NativeViewId](None)))
    assert_false(f.accepts_tab_out(NativeViewId(5), Optional[NativeViewId](None)))


def test_focus_syncing_and_keep_entry() raises:
    var f = NativeViewFocus()
    var v = NativeViewId(9)
    f.set_syncing_from_platform(True)
    f.reconcile(Optional[NativeViewId](v), True, False)
    assert_false(f.owner_hosted_view().__bool__())
    f.set_syncing_from_platform(False)
    # Passive re-sync on the same path without a move does not steal focus.
    f.reconcile(Optional[NativeViewId](v), False, True)
    assert_false(f.owner_hosted_view().__bool__())
    f.request_wrap_self(v, FocusDir.Forward)
    assert_true(f.owner_hosted_view().__bool__())
    var cmd = f.take_command()
    match cmd.value():
        case ResponderCommand.Enter(view, dir, _):
            assert_equal(view.get(), 9)
            assert_false(dir.is_backward())
        case _:
            raise Error("expected Enter")
    f.request_reclaim(Optional[NativeViewId](None))
    assert_false(f.owner_hosted_view().__bool__())


def test_native_view_id_and_placement() raises:
    assert_false(NativeViewId.from_raw(0).__bool__())
    assert_equal(NativeViewId.from_raw(5).value().get(), 5)
    assert_true(NativeViewPlacement.Above == NativeViewPlacement.Above)
    assert_false(NativeViewPlacement.Under == NativeViewPlacement.Above)


def test_inline_u64s_fifo_and_spill() raises:
    var q = InlineU64s()
    assert_true(q.is_empty())
    q.push_back(1)
    q.push_back(2)
    assert_equal(q.len(), 2)
    q.push_back(3)  # spills to overflow
    assert_equal(q.len(), 3)
    assert_true(q.contains(3))
    assert_false(q.contains(4))
    assert_equal(q.pop_front().value(), 1)
    assert_equal(q.pop_front().value(), 2)
    assert_equal(q.pop_front().value(), 3)
    assert_false(q.pop_front().__bool__())
    assert_true(q.is_empty())
    var l = List[UInt64]()
    l.append(8)
    l.append(9)
    var r = InlineU64s.from_list(l)
    assert_equal(len(r.into_list()), 2)
    r.clear()
    assert_true(r.is_empty())


def test_at_once_bits_and_paint_predicates() raises:
    assert_equal(at_once(False, Optional[Bool](None)), 0)
    var spring = at_once(True, Optional[Bool](None))
    assert_true((spring & (UInt16(1) << UInt16(C_FILL))) != 0)
    assert_true((spring & (UInt16(1) << UInt16(8))) != 0)  # blur follows motion
    var own_curve = at_once(True, Optional[Bool](False))
    assert_true((own_curve & (UInt16(1) << UInt16(8))) == 0)
    var p = Paint()
    assert_false(p.paints_box())
    p.colors[C_FILL] = Color(1.0, 1.0, 1.0, 0.7)
    assert_true(p.shows_corners())
    assert_true(p.opaque())
    p.colors[C_FILL] = Color(1.0, 1.0, 1.0, 0.5)
    assert_false(p.opaque())
    p.colors[C_FILL] = Color.TRANSPARENT()
    p.colors[C_BORDER] = Color(0.0, 0.0, 0.0, 1.0)
    assert_false(p.shows_corners())  # a border without width paints no corners
    p.sizes[S_BORDER] = 1.0
    assert_true(p.shows_corners())
    p.intent = 4
    assert_true(p.intends(4))
    assert_false(p.intends(8))
    var s = ScrollSample.basic("0/1", 10.0, 50.0, False)
    assert_equal(s.raw_offset_y, 10.0)
    assert_false(s.painted_thumb.__bool__())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
