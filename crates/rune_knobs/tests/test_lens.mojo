# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lens.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Behaviour checks for the KnobsLens redesign (step 150.3). Upstream lens.rs has no tests; these
# check what its callers rely on: one accessor call per event, none from `assert_state`, a raise
# on a state type mismatch, and clones sharing one refcounted lens.
from std.testing import TestSuite, assert_true, assert_false, assert_equal, assert_raises

from rune_core.keys import Key, KeyEvent, Mods
from rune_edit.single_line import TextEdit
from rune_el.el.tx import Tx
from rune_el.handlers.pointer import PointerEvent
from rune_el.shared_types_86_50 import Drag, Phase, PointerTelemetry, SwipeEdge
from rune_el.states import StateAccess
from rune_knobs.lens import KnobsLens, KnobsPtr, TextEditPtr
from rune_knobs.lib import Knobs


struct Host(Movable):
    var knobs: Knobs
    var lens_calls: Int

    def __init__(out self):
        self.knobs = Knobs.default()
        self.lens_calls = 0


struct Other(Movable):
    var n: Int

    def __init__(out self):
        self.n = 0


def counted_lens(mut s: Host) -> KnobsPtr:
    s.lens_calls += 1
    return Pointer(to=s.knobs).unsafe_origin_cast[MutAnyOrigin]()


def access(mut h: Host) -> StateAccess:
    return StateAccess(Pointer[Host, MutAnyOrigin](to=h))


def make_drag() -> Drag:
    return Drag(
        Phase.Down, 1.0, 2.0, 30.0, 40.0, 1.0, 2.0, 0.0, 0.0, 0.0,
        SIMD[DType.float32, 2](0.0, 0.0), SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0),
        UInt32(1), False, False, False, False, SIMD[DType.float32, 2](0.0, 0.0),
        Optional[SIMD[DType.int32, 2]](), Optional[SwipeEdge](), Mods(),
        SIMD[DType.float32, 2](0.0, 0.0), Float64(0.0), UInt64(0), PointerTelemetry.mouse(),
    )


def open_panel(mut k: Knobs, mut tx: Tx):
    k.open = True


def set_hover(mut k: Knobs, inside: Bool, mut tx: Tx):
    k.hover = "in" if inside else "out"


def eat_key(mut k: Knobs, ev: KeyEvent, mut tx: Tx) -> Bool:
    k.kbd = True
    return True


def drag_width(mut k: Knobs, mut d: Drag, mut tx: Tx):
    k.width = d.x
    d.data = 7.0


def point_cursor(mut k: Knobs, ev: PointerEvent, mut tx: Tx):
    k.cursor = Int(ev.x)


def filter_edit(mut k: Knobs) -> TextEditPtr:
    return Pointer(to=k.edit).unsafe_origin_cast[MutAnyOrigin]()


def test_get_mut_calls_accessor_once() raises:
    var h = Host()
    var lens = KnobsLens.new[Host](counted_lens)
    var k = lens.get_mut(access(h))
    k[].open = True
    assert_true(h.knobs.open)
    assert_equal(h.lens_calls, 1)


def test_assert_state_does_not_call_accessor() raises:
    var h = Host()
    var lens = KnobsLens.new[Host](counted_lens)
    lens.assert_state(access(h))
    assert_equal(h.lens_calls, 0)


def test_mismatch_raises() raises:
    var o = Other()
    var lens = KnobsLens.new[Host](counted_lens)
    var st = StateAccess(Pointer[Other, MutAnyOrigin](to=o))
    with assert_raises(contains="handler registered for a different state type"):
        lens.assert_state(st)
    with assert_raises(contains="handler registered for a different state type"):
        _ = lens.get_mut(st)


def test_clones_share_one_rc() raises:
    var lens = KnobsLens.new[Host](counted_lens)
    assert_equal(lens.strong_count(), 1)
    var h1 = lens.press(open_panel)
    var h2 = lens.hover(set_hover)
    assert_equal(lens.strong_count(), 3)
    _ = h1^
    _ = h2^
    assert_equal(lens.strong_count(), 1)


def test_press_and_hover() raises:
    var h = Host()
    var tx = Tx()
    var lens = KnobsLens.new[Host](counted_lens)
    lens.press(open_panel).call(access(h), tx)
    assert_true(h.knobs.open)
    var hv = lens.hover(set_hover)
    hv.call(access(h), True, tx)
    assert_equal(h.knobs.hover, "in")
    hv.call(access(h), False, tx)
    assert_equal(h.knobs.hover, "out")
    assert_equal(h.lens_calls, 3)


def test_key_drag_pointer() raises:
    var h = Host()
    var tx = Tx()
    var lens = KnobsLens.new[Host](counted_lens)
    assert_true(lens.key(eat_key).call(access(h), KeyEvent.from_key(Key.Text("x")), tx))
    assert_true(h.knobs.kbd)
    var d = make_drag()
    lens.drag(drag_width).call(access(h), d, tx)
    assert_equal(h.knobs.width, 1.0)
    assert_equal(d.data, 7.0)
    var ev = PointerEvent(12.0, 2.0, 3.0, 4.0, 0.0, 0.0, False, PointerTelemetry.mouse())
    lens.pointer(point_cursor).call(access(h), ev, tx)
    assert_equal(h.knobs.cursor, 12)
    assert_equal(h.lens_calls, 3)


def test_handler_mismatch_raises_before_closure() raises:
    var o = Other()
    var tx = Tx()
    var lens = KnobsLens.new[Host](counted_lens)
    with assert_raises(contains="handler registered for a different state type"):
        lens.press(open_panel).call(StateAccess(Pointer[Other, MutAnyOrigin](to=o)), tx)


def test_edit_reaches_text_field() raises:
    var h = Host()
    var lens = KnobsLens.new[Host](counted_lens)
    var e = lens.edit(filter_edit)
    var p = e(access(h))
    p[] = TextEdit("gap")
    assert_equal(h.knobs.edit.text, "gap")
    assert_equal(h.lens_calls, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
