# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lib.rs (l.103 Action, l.405-425 builders)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the panel-off knobs builders: prints the same lines as golden_rust.rs."""
from rune_el.el_el import El, el
from rune_el.el.tx import Tx
from rune_text_types.tt_direction import Direction
from rune_knobs.lib import Action, Knobs, Group, layer, inline, side, actions
from rune_knobs.style import Style


struct Counter(Movable):
    var n: Int

    def __init__(out self):
        self.n = 0


def bump_a(mut s: Counter, mut tx: Tx):
    s.n += 1


def bump_b(mut s: Counter, mut tx: Tx):
    s.n += 10


def line(name: String, e: El[Counter]):
    var key = String("-")
    var k = e.key_ref()
    if k:
        key = k.value()
    var dir_s = String("-")
    var d = e.nodes[0].cold.rare.dir
    if d:
        if d.value() == Direction.Ltr:
            dir_s = "Ltr"
        elif d.value() == Direction.Rtl:
            dir_s = "Rtl"
        else:
            dir_s = "Auto"
    var unm = 1 if e.nodes[0].cold.rare.unmirrored else 0
    print(name + " key=" + key + " dir=" + dir_s + " unmirrored=" + String(unm) + " children=" + String(e.child_count()))


def main():
    var k = Knobs.default()
    var groups = List[Group]()
    var style = Style.dark()
    line("layer", layer[Counter](k, groups, style))
    line("inline", inline[Counter](k, groups, style, True))
    line("side", side[Counter](el[Counter]().key("page"), k, groups, style))
    var acts = List[Action[Counter]]()
    acts.append(Action[Counter]("A", "Bump one", bump_a))
    acts.append(Action[Counter]("B", "Bump ten", bump_b))
    line("actions", actions[Counter](style, acts))
    var s = Counter()
    var tx = Tx()
    for a in acts:
        print("action cap=" + String(a.cap) + " label=" + String(a.label))
        a.run(s, tx)
    print("ran n=" + String(s.n))
