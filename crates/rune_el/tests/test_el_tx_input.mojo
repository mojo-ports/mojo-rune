# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/operation.rs
# (the `DragOperations` doc example and `resolve`) and crates/rune-el/src/el/tx/keys.rs,
# press.rs and drop.rs. Checks the input value types `Tx` carries: they need no threads, unwinding
# or GPU. Upstream has no separate `#[test]` file for these types.
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune_core.keys import Mods

from rune_el.el.tx import Tx
from rune_el.el.tx_input import (
    DragOperation,
    DragOperations,
    FileDragId,
    InputCause,
    KeyFallback,
    PointerButton,
    PressActivation,
)


def _mods(shift: Bool = False, ctrl: Bool = False, alt: Bool = False) -> Mods:
    var m = Mods()
    m.shift = shift
    m.ctrl = ctrl
    m.alt = alt
    return m


def test_drag_operations_doc_example() raises:
    # Upstream: `let allowed = COPY | MOVE; contains(Move); resolve(shift) == Move`.
    var allowed = DragOperations.from_operation(DragOperation.Copy).union(
        DragOperations.from_operation(DragOperation.Move)
    )
    assert_true(allowed.contains(DragOperation.Move))
    assert_false(allowed.contains(DragOperation.Link))
    assert_true(allowed.resolve(_mods(shift=True)).value() == DragOperation.Move)


def test_drag_operations_empty_and_all() raises:
    var none = DragOperations()
    assert_true(none.is_empty())
    assert_false(none.resolve(Mods()))
    var all = DragOperations.all()
    assert_true(all.contains(DragOperation.Copy))
    assert_true(all.contains(DragOperation.Move))
    assert_true(all.contains(DragOperation.Link))
    assert_false(all.contains(DragOperation.Ask))


def test_drag_operations_with_and_intersection() raises:
    var copy = DragOperations.from_operation(DragOperation.Copy)
    var grown = copy.with_op(DragOperation.Link)
    assert_true(grown.contains(DragOperation.Link))
    var both = grown.intersection(DragOperations.from_operation(DragOperation.Link))
    assert_true(both.contains(DragOperation.Link))
    assert_false(both.contains(DragOperation.Copy))


def test_drag_resolve_modifiers() raises:
    var all = DragOperations.all()
    # Alt prefers Link when offered.
    assert_true(all.resolve(_mods(alt=True)).value() == DragOperation.Link)
    # Ctrl+Shift prefers Link too.
    assert_true(all.resolve(_mods(shift=True, ctrl=True)).value() == DragOperation.Link)
    # Ctrl alone prefers Copy.
    assert_true(all.resolve(_mods(ctrl=True)).value() == DragOperation.Copy)
    # No modifier falls back to Copy first.
    assert_true(all.resolve(Mods()).value() == DragOperation.Copy)


def test_drag_resolve_fallback_order() raises:
    # Without Copy, no modifier falls back to Move, then Link.
    var move_link = DragOperations.from_operation(DragOperation.Move).with_op(DragOperation.Link)
    assert_true(move_link.resolve(Mods()).value() == DragOperation.Move)
    var link_only = DragOperations.from_operation(DragOperation.Link)
    assert_true(link_only.resolve(Mods()).value() == DragOperation.Link)
    # Ask is the last resort.
    var ask_only = DragOperations.from_operation(DragOperation.Ask)
    assert_true(ask_only.resolve(Mods()).value() == DragOperation.Ask)


def test_pointer_button_bits() raises:
    assert_equal(Int(PointerButton.primary().bit()), 0)
    assert_equal(Int(PointerButton.middle().bit()), 1)
    assert_equal(Int(PointerButton.back().bit()), 2)
    assert_equal(Int(PointerButton.forward().bit()), 4)
    assert_equal(Int(PointerButton.other(7).bit()), 8)
    assert_equal(Int(PointerButton.secondary().bit()), 16)
    assert_true(PointerButton.other(7) == PointerButton.other(7))
    assert_false(PointerButton.other(7) == PointerButton.other(8))


def test_file_drag_id_rejects_zero() raises:
    assert_false(FileDragId.from_raw(0))
    var id = FileDragId.from_raw(5).value()
    assert_equal(Int(id.raw), 5)


def test_tx_input_defaults_and_readers() raises:
    # A `Tx` no runtime made reads as no key fallback, no cause and a primary button.
    var tx = Tx()
    assert_false(tx.key_fallback_of())
    assert_false(tx.input_cause_of())
    assert_false(tx.press_activation_of())
    assert_true(tx.button_of() == PointerButton.primary())
    assert_false(tx.drag_id_of())
    assert_true(tx.drag_operations_of().is_empty())

    tx.input_cause = Optional[InputCause](InputCause.Paste)
    tx.key_fallback = Optional[KeyFallback](KeyFallback.Close)
    tx.press_activation = Optional[PressActivation](PressActivation.Activating)
    tx.drag_id = FileDragId.from_raw(9)
    assert_true(tx.input_cause_of().value() == InputCause.Paste)
    assert_true(tx.key_fallback_of().value() == KeyFallback.Close)
    assert_true(tx.press_activation_of().value() == PressActivation.Activating)
    assert_equal(Int(tx.drag_id_of().value().raw), 9)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
