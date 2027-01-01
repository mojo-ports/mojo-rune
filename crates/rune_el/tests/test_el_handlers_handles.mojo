# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/handles.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Behaviour checks for the partial handle port (step 86.16) and the handler aliases (86.11). Upstream
# has no tests for handles.rs or help.rs; these check that each handle downcasts, calls its closure
# with the right arguments, and raises on a state type mismatch.
from std.testing import TestSuite, assert_true, assert_false, assert_equal, assert_raises

from rune_core.keys import Key, KeyEvent, Mods
from rune_el.el.help import HELP_KEY, HELP_ROW, HelpKey, TextHelp, help_words
from rune_el.el.handlers.handles import (
    BoolHandler,
    DragHandler,
    KeyHandler,
    LayoutHandler,
    MagicTapHandler,
    PointerHandler,
    PointerLockHandler,
    StepHandler,
    TxHandler,
    ValueHandler,
)
from rune_el.el.text_spec.mod import REVEAL_UNIT_DEFAULT, RevealUnit
from rune_el.el.tx import Tx
from rune_el.handlers.pointer import PointerEvent
from rune_el.shared_types_86_50 import Drag, Phase, PointerTelemetry, SwipeEdge
from rune_el.states import StateAccess
from rune_el.shared_types_86_1 import Side


@fieldwise_init
struct Counter(Copyable, Movable):
    var n: Int
    var last_bool: Bool
    var last_step: Int32
    var last_value: Float64


@fieldwise_init
struct Other(Copyable, Movable):
    var n: Int


def make_drag() -> Drag:
    return Drag(
        Phase.Down, 1.0, 2.0, 30.0, 40.0, 1.0, 2.0, 0.0, 0.0, 0.0,
        SIMD[DType.float32, 2](0.0, 0.0), SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0),
        UInt32(1), False, False, False, False, SIMD[DType.float32, 2](0.0, 0.0),
        Optional[SIMD[DType.int32, 2]](), Optional[SwipeEdge](), Mods(),
        SIMD[DType.float32, 2](0.0, 0.0), Float64(0.0), UInt64(0), PointerTelemetry.mouse(),
    )


def test_tx_handler_new_downcasts_and_calls() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = TxHandler.new[Counter](bump_counter)
    h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), tx)
    assert_equal(st.n, 1)


def bump_counter(mut c: Counter, mut tx: Tx):
    c.n += 1


def test_tx_handler_mismatch_raises() raises:
    var other = Other(5)
    var tx = Tx()
    var h = TxHandler.new[Counter](bump_counter)
    with assert_raises(contains="handler registered for a different state type"):
        h.call(StateAccess(Pointer[Other, MutAnyOrigin](to=other)), tx)
    assert_equal(other.n, 5)


def test_tx_handler_any_ignores_state() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = TxHandler.any(bump_any)
    h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), tx)
    assert_equal(st.n, 0)


def bump_any(mut tx: Tx):
    pass


def test_bool_handler_passes_value() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = BoolHandler.new[Counter](set_bool)
    h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), True, tx)
    assert_true(st.last_bool)


def set_bool(mut c: Counter, v: Bool, mut tx: Tx):
    c.last_bool = v


def test_step_and_value_handlers() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var s = StepHandler.new[Counter](set_step)
    s.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), Int32(-3), tx)
    assert_equal(st.last_step, Int32(-3))
    var v = ValueHandler.new[Counter](set_value)
    v.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), 2.5, tx)
    assert_equal(st.last_value, 2.5)


def set_step(mut c: Counter, d: Int32, mut tx: Tx):
    c.last_step = d


def set_value(mut c: Counter, v: Float64, mut tx: Tx):
    c.last_value = v


def test_key_handler_returns_consumed_flag() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = KeyHandler.new[Counter](consume_key)
    var ev = KeyEvent.from_key(Key.Text("x"))
    assert_true(h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), ev, tx))


def consume_key(mut c: Counter, ev: KeyEvent, mut tx: Tx) -> Bool:
    return True


def test_drag_handler_mutates_gesture() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = DragHandler.new[Counter](touch_drag)
    var d = make_drag()
    h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), d, tx)
    assert_equal(d.data, 7.0)


def touch_drag(mut c: Counter, mut d: Drag, mut tx: Tx):
    d.data = 7.0


def test_magic_tap_handler_returns_flag() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var h = MagicTapHandler.new[Counter](tap)
    assert_true(h.call(StateAccess(Pointer[Counter, MutAnyOrigin](to=st)), tx))


def tap(mut c: Counter, mut tx: Tx) -> Bool:
    return True


def test_layout_pointer_and_lock_handlers_construct() raises:
    var st = Counter(0, False, 0, 0.0)
    var tx = Tx()
    var sa = StateAccess(Pointer[Counter, MutAnyOrigin](to=st))
    var l = LayoutHandler.new[Counter](layout_new)
    l.call(sa, SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0), tx)
    assert_equal(st.last_value, 3.0)
    var p = PointerHandler.new[Counter](pointer_new)
    var ev = PointerEvent(1.0, 2.0, 3.0, 4.0, 0.0, 0.0, False, PointerTelemetry.mouse())
    p.call(sa, ev, tx)
    assert_equal(st.n, 10)
    var lock = PointerLockHandler.new[Counter](lock_new)
    lock.call(sa, SIMD[DType.float32, 2](1.0, -1.0), tx)
    assert_equal(st.last_step, Int32(-1))


def layout_new(mut c: Counter, rect: SIMD[DType.float32, 4], mut tx: Tx):
    c.last_value = Float64(rect[2])


def pointer_new(mut c: Counter, ev: PointerEvent, mut tx: Tx):
    c.n = 10


def lock_new(mut c: Counter, delta: SIMD[DType.float32, 2], mut tx: Tx):
    c.last_step = Int32(delta[1])


def test_help_words_joins_keys_and_rows() raises:
    assert_equal(help_words("plain text"), "plain text")
    var help = "Open" + HELP_KEY + "⌘" + HELP_KEY + "K" + HELP_ROW + "Close"
    assert_equal(help_words(help), "Open ⌘ K\nClose")
    assert_equal(HelpKey.text("K").label, "K")


def test_text_help_fields() raises:
    var tip = TextHelp(0, 5, "Unused variable").with_side(Side.Top).with_delay(0.15)
    assert_equal(Int(tip.start), 0)
    assert_equal(Int(tip.end), 5)
    assert_equal(tip.text(), "Unused variable")
    assert_true(tip.preferred_side() == Optional[Side](Side.Top))


def test_reveal_unit_default_is_word() raises:
    assert_true(REVEAL_UNIT_DEFAULT == RevealUnit.Word)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
