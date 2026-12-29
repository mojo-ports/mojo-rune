# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the el core subset: 5 small El trees built through the rune.lib facade.

Prints the same lines as golden_rust.rs: one line per node in preorder (depth, child count, text, fill, radius,
opacity), floats as hex bits. Layout style is not dumped (the Rust CompactStyle is not part of the port's dump).
"""
from std.memory import bitcast

from rune.lib import El, el, row, col, text, spacer
from rune_core.color import Color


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
