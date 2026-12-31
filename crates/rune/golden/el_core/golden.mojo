# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the el core subset: 5 small El trees built through the rune.lib facade, then Drag, Phase,
SwipeEdge, PointerKind, DragAutoScroll and Direction values through the rune.el facade.

Prints the same lines as golden_rust.rs: one line per node in preorder (depth, child count, text, fill, radius,
opacity), floats as hex bits. Layout style is not dumped (the Rust CompactStyle is not part of the port's dump).
"""
from std.memory import bitcast

from rune.lib import El, el, row, col, text, spacer, TxHandler, BoolHandler, DragHandler, StepHandler, ValueHandler, KeyHandler
from rune.el.mod import (
    BoolHandler,
    Direction,
    Drag,
    DragAutoScroll,
    DragHandler,
    KeyHandler,
    Phase,
    PointerEvent,
    PointerKind,
    StateAccess,
    StateRef,
    StepHandler,
    SwipeEdge,
    Tx,
    TxHandler,
    ValueHandler,
)
from rune_core.color import Color
from rune_core.keys import Mods
from rune_el.shared_types_86_50 import PointerTelemetry

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]


struct State:
    var on: Bool

    def __init__(out self):
        self.on = False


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


def cl(c: Color) -> String:
    return fb(c.r) + "," + fb(c.g) + "," + fb(c.b) + "," + fb(c.a)


def dump(e: El[State], node: Int, depth: Int):
    var text_s = String("-")
    if e.nodes[node].has_text:
        text_s = e.nodes[node].t_content
    print(
        String(depth) + " n=" + String(e.child_count(node)) + " text=" + text_s + " fill=" + cl(e.nodes[node].fill)
        + " radius=" + fb(e.nodes[node].radius) + " opacity=" + fb(e.nodes[node].opacity)
    )
    for k in range(e.child_count(node)):
        dump(e, e.child_index(node, k), depth + 1)


def phase_name(p: Phase) -> String:
    if p == Phase.Down:
        return "Down"
    if p == Phase.Move:
        return "Move"
    return "Up"


def edge_name(e: SwipeEdge) -> String:
    if e == SwipeEdge.Left:
        return "Left"
    if e == SwipeEdge.Right:
        return "Right"
    if e == SwipeEdge.Top:
        return "Top"
    return "Bottom"


def kind_name(k: PointerKind) -> String:
    if k == PointerKind.Mouse:
        return "Mouse"
    if k == PointerKind.Touch:
        return "Touch"
    return "Pen"


def dir_name(d: Direction) -> String:
    if d == Direction.Ltr:
        return "Ltr"
    if d == Direction.Rtl:
        return "Rtl"
    return "Auto"


def b(v: Bool) -> String:
    return "true" if v else "false"


def drag(phase: Phase, x: Float32, dx: Float32, clicks: UInt32, cancelled: Bool, edge: Optional[SwipeEdge]) -> Drag:
    return Drag(
        phase,
        x,
        Float32(2.5),
        Float32(100.0),
        Float32(40.0),
        x - dx,
        Float32(2.5),
        dx,
        Float32(0.0),
        Float32(0.0),
        F2(0.0, 0.0),
        F4(0.0, 0.0, 0.0, 0.0),
        clicks,
        cancelled,
        False,
        False,
        Bool(edge),
        F2(x, 2.5),
        Optional[SIMD[DType.int32, 2]](),
        edge,
        Mods(),
        F2(0.0, 0.0),
        Float64(0.0),
        UInt64(0),
        PointerTelemetry.mouse(),
    )


def main():
    var c1 = Color(0.25, 0.5, 0.75, 1.0)
    var c2 = Color(0.1, 0.2, 0.3, 0.5)
    var trees = List[El[State]]()
    trees.append(text[State]("hello"))
    trees.append(
        row[State]().gap(4.0).child(text[State]("ab")).child(spacer[State]()).child(
            el[State]().size(10.0, 6.0).fill(c1).radius(3.0)
        )
    )
    trees.append(col[State]().child(el[State]().fill(c2).opacity(0.5).child(text[State]("x"))))
    trees.append(
        el[State]().radius(4.0).fill(c1).child(el[State]().key("knob").size(18.0, 18.0).radius(9.0).fill(c2).opacity(0.25))
    )
    trees.append(
        col[State]().gap(8.0).child(row[State]().child(spacer[State]()).child(text[State]("a long label"))).child(
            el[State]().size(2.0, 2.0).fill(c2)
        )
    )
    var names = List[String]()
    names.append("text")
    names.append("row_gap")
    names.append("col_opacity")
    names.append("radius_key")
    names.append("col_nested")
    for i in range(len(trees)):
        print("tree " + String(i + 1) + " " + names[i])
        dump(trees[i], 0, 0)
    var drags = List[Drag]()
    drags.append(drag(Phase.Down, 10.0, 0.0, 1, False, Optional[SwipeEdge]()))
    drags.append(drag(Phase.Move, 24.5, 14.5, 1, False, Optional[SwipeEdge]()))
    drags.append(drag(Phase.Up, 30.0, 20.0, 2, True, Optional[SwipeEdge](SwipeEdge.Left)))
    for i in range(len(drags)):
        var d = drags[i]
        var edge_s = String("None")
        if d.edge:
            edge_s = "Some(" + edge_name(d.edge.value()) + ")"
        print(
            "drag " + String(i + 1) + " phase=" + phase_name(d.phase) + " x=" + fb(d.x) + " start_x=" + fb(d.start_x)
            + " dx=" + fb(d.dx) + " clicks=" + String(d.clicks) + " cancelled=" + b(d.cancelled) + " touch="
            + b(d.touch) + " edge=" + edge_s + " kind=" + kind_name(d.telemetry.kind) + " down="
            + b(d.phase == Phase.Down)
        )
    var edges = [SwipeEdge.Left, SwipeEdge.Right, SwipeEdge.Top, SwipeEdge.Bottom]
    for e in edges:
        print("edge " + String(e.index()) + " " + edge_name(e))
    var kinds = [PointerKind.Mouse, PointerKind.Touch, PointerKind.Pen]
    for k in kinds:
        # Upstream `PointerKind::default()` is `Mouse`.
        print("pointer_kind " + kind_name(k) + " default=" + b(k == PointerKind.Mouse))
    var auto_names = ["default", "custom", "disabled"]
    var autos = List[DragAutoScroll]()
    autos.append(DragAutoScroll.default())
    autos.append(DragAutoScroll.new(20.0, 300.0).min_speed(30.0))
    autos.append(DragAutoScroll.disabled())
    var points: List[Float32] = [-5.0, 0.0, 10.0, 50.0, 150.0, 290.0, 300.0, 320.0]
    for i in range(len(autos)):
        var line = "auto " + auto_names[i] + " enabled=" + b(autos[i].is_enabled())
        for p in points:
            line += " " + fb(autos[i].speed(p, 0.0, 300.0))
        print(line)
    var dir_names = ["latin", "hebrew", "digits"]
    var dir_texts = ["abc", "\u05e9\u05dc\u05d5\u05dd", "123"]
    for i in range(len(dir_names)):
        var d = Direction.of(dir_texts[i])
        var of_s = String("None")
        var rtl = False
        if d:
            of_s = "Some(" + dir_name(d.value()) + ")"
            rtl = d.value().is_rtl()
        print("direction " + dir_names[i] + " of=" + of_s + " rtl=" + b(rtl))
    print("direction default=" + dir_name(Direction.default()))
