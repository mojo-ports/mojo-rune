# Golden driver for el/rare/clone.mojo, el/scroll/drag_pointer_kinds.mojo and el/scroll/drag_auto_scroll.mojo.
# Prints the same lines as main.rs (the Rust reference), floats as hex bits, so `cmp` can check them.
from std.math import nan
from std.memory import bitcast

from rune_el.el.rare import ElCold, ElRare, ScrollEdges
from rune_el.el.rare.clone import clone_el_cold
from rune_el.el.scroll.drag_auto_scroll import DragAutoScroll
from rune_el.el.scroll.drag_pointer_kinds import (
    DRAG_KIND_MOUSE,
    DRAG_KIND_PEN,
    DRAG_KIND_TOUCH,
    allows_drag_pointer_kind,
    drag_pointer_kinds_mask,
    set_scroll_drag_pointer_kinds,
    set_scroll_mouse_drag,
    with_drag_pointer_kinds_mask,
)
from rune_el.shared_types_86_50 import PointerKind


def hex8(v: UInt32) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 28
    while shift >= 0:
        var d = Int((v >> UInt32(shift)) & 0xF)
        out += String(digits[byte=d])
        shift -= 4
    return out


def fb(v: Float32) -> String:
    return hex8(bitcast[DType.uint32](v))


def hex2(v: UInt8) -> String:
    var digits = String("0123456789abcdef")
    var hi = Int(v >> 4)
    var lo = Int(v & 0xF)
    return String(digits[byte=hi]) + String(digits[byte=lo])


def kinds_name(mask: UInt8) -> String:
    var s = String("")
    if (mask & DRAG_KIND_MOUSE) != 0:
        s += "M"
    if (mask & DRAG_KIND_TOUCH) != 0:
        s += "T"
    if (mask & DRAG_KIND_PEN) != 0:
        s += "P"
    if s == "":
        s = "-"
    return s


def tf(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def kinds_of(m: Int) -> List[PointerKind]:
    var out = List[PointerKind]()
    if (m & 1) != 0:
        out.append(PointerKind.Mouse)
    if (m & 2) != 0:
        out.append(PointerKind.Touch)
    if (m & 4) != 0:
        out.append(PointerKind.Pen)
    return out^


def probe(p: Float32, dflt: DragAutoScroll, custom: DragAutoScroll, zero: DragAutoScroll, capped: DragAutoScroll):
    print(
        "p", Int(p), "dflt", fb(dflt.speed(p, 0.0, 300.0)), "custom", fb(custom.speed(p, 0.0, 300.0)),
        "zero", fb(zero.speed(p, 0.0, 300.0)), "capped", fb(capped.speed(p, 0.0, 300.0)),
    )


def main() raises:
    print("default mask", kinds_name(drag_pointer_kinds_mask(ScrollEdges())), "bounce 0")
    for m in range(8):
        var edges = ScrollEdges()
        set_scroll_drag_pointer_kinds(edges, kinds_of(m))
        print(
            "set", kinds_name(UInt8(m)), "-> enc", hex2(edges.always_bounce), "read",
            kinds_name(drag_pointer_kinds_mask(edges)), "touch", tf(allows_drag_pointer_kind(edges, PointerKind.Touch)),
        )
    var keep = ScrollEdges()
    keep.always_bounce = UInt8(3) | UInt8(4)
    var pen_mouse = List[PointerKind]()
    pen_mouse.append(PointerKind.Mouse)
    pen_mouse.append(PointerKind.Pen)
    set_scroll_drag_pointer_kinds(keep, pen_mouse)
    print("keep 07 ->", hex2(keep.always_bounce), "mask", kinds_name(drag_pointer_kinds_mask(keep)))

    var on = ScrollEdges()
    set_scroll_mouse_drag(on, True)
    var mouse_on = on.always_bounce
    set_scroll_mouse_drag(on, False)
    var mouse_off = on.always_bounce
    var pen_kept = ScrollEdges()
    pen_kept.always_bounce = keep.always_bounce
    set_scroll_mouse_drag(pen_kept, True)
    print(
        "mouse on", hex2(mouse_on), "off", hex2(mouse_off), "pen_kept", kinds_name(drag_pointer_kinds_mask(pen_kept)),
    )
    var mouse_edges = ScrollEdges()
    mouse_edges.always_bounce = mouse_on
    print("pen allowed", tf(allows_drag_pointer_kind(mouse_edges, PointerKind.Pen)),
          "mouse allowed", tf(allows_drag_pointer_kind(mouse_edges, PointerKind.Mouse)))

    var zero = DragAutoScroll.disabled()
    var dflt = DragAutoScroll.default()
    var custom = DragAutoScroll.new(20.0, 500.0).min_speed(100.0).max_zone_fraction(0.25)
    var capped = DragAutoScroll.new(40.0, 300.0).max_speed(200.0).min_speed(250.0).edge_zone(nan[DType.float32]())
    probe(-10.0, dflt, custom, zero, capped)
    probe(0.0, dflt, custom, zero, capped)
    probe(10.0, dflt, custom, zero, capped)
    probe(48.0, dflt, custom, zero, capped)
    probe(100.0, dflt, custom, zero, capped)
    probe(150.0, dflt, custom, zero, capped)
    probe(252.0, dflt, custom, zero, capped)
    probe(260.0, dflt, custom, zero, capped)
    probe(290.0, dflt, custom, zero, capped)
    probe(300.0, dflt, custom, zero, capped)
    probe(310.0, dflt, custom, zero, capped)
    print("nan", fb(dflt.speed(nan[DType.float32](), 0.0, 300.0)), "extent0", fb(dflt.speed(5.0, 10.0, 10.0)),
          "edge", fb(capped.edge_zone_points()), "max", fb(capped.max_speed_points()))
    print("enabled", tf(dflt.is_enabled()), tf(zero.is_enabled()), tf(custom.is_enabled()),
          Int(capped.min_speed_points()))

    var cold = ElCold()
    cold.rare.scroll_edges.always_bounce = keep.always_bounce
    cold.rare.scroll_edges.margin = 12.5
    cold.rare.enter_delay = 0.25
    cold.time_scale = 2.0
    var cold2 = clone_el_cold(cold)
    cold2.rare.scroll_edges.always_bounce = with_drag_pointer_kinds_mask(cold2.rare.scroll_edges.always_bounce,
        drag_pointer_kinds_mask(cold2.rare.scroll_edges) | DRAG_KIND_MOUSE)
    cold2.rare.enter_delay = 1.5
    print("clone orig", hex2(cold.rare.scroll_edges.always_bounce), fb(cold.rare.scroll_edges.margin),
          fb(cold.rare.enter_delay), "time", fb(cold.time_scale))
    print("clone copy", hex2(cold2.rare.scroll_edges.always_bounce), fb(cold2.rare.scroll_edges.margin),
          fb(cold2.rare.enter_delay), "time", fb(cold2.time_scale))
    var same = cold.rare.enter_delay == cold2.rare.enter_delay and cold.rare.scroll_edges.always_bounce == cold2.rare.scroll_edges.always_bounce
    print("clone equal", tf(same))
