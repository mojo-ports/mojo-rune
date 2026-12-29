# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/el.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flat-core el golden driver (step 129.3, task H4): 4 El trees through rune.flat_core.el.

Prints the same lines as src/main.rs (the Rust printer that includes upstream el.rs): one `node` line per node in
preorder, then the press handler fired on a counter state, then the clip intersections. Floats are 32-bit IEEE hex
bits; a Len is `tag:bits`. The gate is `run.sh` printing `diff lines: 0`.
"""
from std.memory import bitcast

from rune.flat_core.el import El, Tx, ClipAxes, el, row, col, text
from rune_core.color import Color
from rune_layout.length import Len


struct State(Movable):
    var count: Int
    var tx_calls: Int

    def __init__(out self):
        self.count = 0
        self.tx_calls = 0


def inc(mut s: State):
    s.count += 1


def bump(mut s: State, mut tx: Tx):
    _ = tx
    s.count += 10
    s.tx_calls += 1


def hex8(bits: UInt32) -> String:
    var digits = "0123456789abcdef"
    var s = String()
    for k in range(7, -1, -1):
        var nib = Int((bits >> UInt32(4 * k)) & UInt32(15))
        s += String(digits[byte=nib : nib + 1])
    return s


def fb(x: Float32) -> String:
    return hex8(bitcast[DType.uint32](x))


def cl(c: Color) -> String:
    return fb(c.r) + "," + fb(c.g) + "," + fb(c.b) + "," + fb(c.a)


def ln(l: Len) -> String:
    return String(Int(l.tag)) + ":" + fb(l.value)


def print_node(e: El[State], depth: Int):
    var key = String("-")
    if e._key:
        key = e._key.value()
    var role = String("group")
    if e._role:
        role = e._role.value()
    var text_s = String("-")
    if e.text:
        text_s = e.text.value().content
    var pad = e.style.padding()
    var gap = e.style.gap()
    var ins = e.style.inset()
    var size = e.style.size()
    var line = "node d=" + String(depth) + " role=" + role + " key=" + key
    line += " kids=" + String(len(e.children)) + " text=" + text_s
    line += " fill=" + cl(e._fill) + " hover=" + cl(e._hover)
    line += " border=" + fb(e.border_width) + ":" + cl(e._border)
    line += " radii=" + fb(e.radii[0]) + "," + fb(e.radii[1]) + "," + fb(e.radii[2]) + "," + fb(e.radii[3])
    line += " shadows=" + String(len(e.shadows))
    line += " focusable=" + ("1" if e._focusable else "0")
    line += " size=" + ln(size.width) + "," + ln(size.height)
    line += " pad=" + ln(pad.left) + "|" + ln(pad.right) + "|" + ln(pad.top) + "|" + ln(pad.bottom)
    line += " gap=" + ln(gap.width) + "," + ln(gap.height)
    line += " inset=" + ln(ins.left) + "|" + ln(ins.right) + "|" + ln(ins.top) + "|" + ln(ins.bottom)
    line += " press=" + ("1" if e._on_press else "0")
    print(line)


def walk(e: El[State], depth: Int, mut st: State):
    print_node(e, depth)
    if e._on_press:
        var tx = Tx()
        var p = e._on_press.value().copy()
        p.call(st, tx)
        print("press d=" + String(depth) + " count=" + String(st.count) + " tx_calls=" + String(st.tx_calls))
    for i in range(len(e.children)):
        walk(e.children[i], depth + 1, st)


def tree1() -> El[State]:
    return (
        col[State]()
        .size(120.0, 80.0)
        .gap(4.0)
        .px(8.0)
        .py(2.0)
        .fill(Color.WHITE())
        .radius(3.0)
        .border(1.0, Color.TRANSPARENT())
        .child(text[State]("hello").color(Color.BLACK()))
        .child(row[State]().w_full().h_full().center().child(el[State]().absolute(10.0, 20.0).on_press(inc)))
    )


def tree2() -> El[State]:
    return (
        row[State]()
        .key("bar")
        .gap(2.0)
        .child(el[State]().on_press(inc).child(text[State]("a")))
        .child(el[State]().role("link").on_press_tx(bump).focusable(True))
    )


def tree3() -> El[State]:
    return (
        col[State]()
        .shadow(2.0, 4.0, Color.WHITE())
        .hover(Color.BLACK())
        .radius(2.0)
        .focusable(True)
        .label("x")
        .checked(True)
        .child(text[State]("b").color(Color.WHITE()))
        .child(el[State]().on_press_tx(bump).border(0.5, Color.WHITE()).center_y().px(1.0))
    )


def tree4() -> El[State]:
    return (
        col[State]()
        .w_full()
        .child(text[State]("c"))
        .child(el[State]().role("tab").on_press(inc).size(10.0, 10.0).py(3.0).gap(1.0))
    )


def run_tree(i: Int, tree: El[State]):
    print("tree " + String(i))
    var st = State()
    walk(tree, 0, st)
    print("final count=" + String(st.count) + " tx_calls=" + String(st.tx_calls))


def main():
    run_tree(0, tree1())
    run_tree(1, tree2())
    run_tree(2, tree3())
    run_tree(3, tree4())
    var outer = SIMD[DType.float32, 4](0.0, 0.0, 100.0, 50.0)
    var rect = SIMD[DType.float32, 4](10.0, -5.0, 200.0, 30.0)
    var both = ClipAxes.both().intersect(outer, rect)
    var x = ClipAxes.x().intersect(outer, rect)
    var y = ClipAxes.y().intersect(outer, rect)
    print("clip both " + fb(both[0]) + "," + fb(both[1]) + "," + fb(both[2]) + "," + fb(both[3]))
    print("clip x " + fb(x[0]) + "," + fb(x[1]) + "," + fb(x[2]) + "," + fb(x[3]))
    print("clip y " + fb(y[0]) + "," + fb(y[1]) + "," + fb(y[2]) + "," + fb(y[3]))
