# Golden driver: prints the KnobsLens trace from the Mojo port in the same format as rust/main.rs.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lens.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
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


def counted_lens(mut s: Host) -> KnobsPtr:
    s.lens_calls += 1
    return Pointer(to=s.knobs).unsafe_origin_cast[MutAnyOrigin]()


def access(mut h: Host) -> StateAccess:
    return StateAccess(Pointer[Host, MutAnyOrigin](to=h))


def b(v: Bool) -> String:
    return "true" if v else "false"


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


def main() raises:
    var h = Host()
    var tx = Tx()
    var lens = KnobsLens.new[Host](counted_lens)
    print("rc", lens.strong_count())
    lens.assert_state(access(h))
    print("assert_state calls", h.lens_calls)
    lens.get_mut(access(h))[].open = False
    print("get_mut calls", h.lens_calls)
    var press = lens.press(open_panel)
    var hover = lens.hover(set_hover)
    var key = lens.key(eat_key)
    var drag = lens.drag(drag_width)
    var pointer = lens.pointer(point_cursor)
    var edit = lens.edit(filter_edit)
    print("rc", lens.strong_count())
    press.call(access(h), tx)
    print("press open", b(h.knobs.open), "calls", h.lens_calls)
    hover.call(access(h), True, tx)
    print("hover", h.knobs.hover, "calls", h.lens_calls)
    hover.call(access(h), False, tx)
    print("hover", h.knobs.hover, "calls", h.lens_calls)
    var used = key.call(access(h), KeyEvent.from_key(Key.Text("x")), tx)
    print("key", b(used), "kbd", b(h.knobs.kbd), "calls", h.lens_calls)
    var d = Drag(
        Phase.Down, 30.0, 2.0, 30.0, 40.0, 1.0, 2.0, 0.0, 0.0, 0.0,
        SIMD[DType.float32, 2](0.0, 0.0), SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0),
        UInt32(1), False, False, False, False, SIMD[DType.float32, 2](0.0, 0.0),
        Optional[SIMD[DType.int32, 2]](), Optional[SwipeEdge](), Mods(),
        SIMD[DType.float32, 2](0.0, 0.0), Float64(0.0), UInt64(0), PointerTelemetry.mouse(),
    )
    drag.call(access(h), d, tx)
    print("drag width", Int(h.knobs.width), "data", Int(d.data), "calls", h.lens_calls)
    var ev = PointerEvent(12.0, 2.0, 3.0, 4.0, 0.0, 0.0, False, PointerTelemetry.mouse())
    pointer.call(access(h), ev, tx)
    print("pointer cursor", h.knobs.cursor, "calls", h.lens_calls)
    edit(access(h))[] = TextEdit("gap")
    print("edit", h.knobs.edit.text, "calls", h.lens_calls)
    _ = press^
    _ = hover^
    _ = key^
    _ = drag^
    _ = pointer^
    _ = edit^
    print("rc", lens.strong_count())
