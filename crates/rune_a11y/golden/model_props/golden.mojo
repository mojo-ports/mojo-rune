# Golden driver for the model/props port (step 84.7, merged into 84.2). Mirrors golden_rust.rs line for
# line: same generator, same call order, same output format. Run by run.sh in this directory.
from std.collections import Optional

from rune_a11y.geometry import Affine, Rect
from rune_a11y.model.mod import Node, NodeId
from rune_a11y.model.props import (
    action_mask,
    add_action,
    character_lengths,
    character_positions,
    children,
    clear_actions,
    clear_bounds,
    clear_character_lengths,
    clear_character_positions,
    clear_children,
    clear_description,
    clear_disabled,
    clear_expanded,
    clear_hidden,
    clear_label,
    clear_multiline,
    clear_next_on_line,
    clear_scroll_x,
    clear_selected,
    clear_text_direction,
    clear_transform,
    clear_value,
    description,
    is_disabled,
    is_expanded,
    is_hidden,
    is_multiline,
    is_selected,
    label,
    new_node,
    next_on_line,
    push_child,
    remove_action,
    scroll_x,
    set_bounds,
    set_character_lengths,
    set_character_positions,
    set_children,
    set_description,
    set_disabled,
    set_expanded,
    set_hidden,
    set_label,
    set_multiline,
    set_next_on_line,
    set_role,
    set_scroll_x,
    set_selected,
    set_text_direction,
    set_transform,
    set_value,
    supports_action,
    text_direction,
    transform,
    value,
    bounds,
    role,
    set_text_direction,
    clear_text_direction,
)
from rune_a11y.roles import Action, Role, TextDirection


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def v(mut self) -> Float64:
        var m = self.n() % 4001
        return (Float64(Int(m)) - 2000.0) / 16.0

    def pick(mut self, length: Int) -> Int:
        return Int(self.n() % UInt64(length))


def bo(x: Bool) -> String:
    return "1" if x else "0"


def fb(x: Float64) -> String:
    return String(x.to_bits[DType.uint64]())


def ob(o: Optional[String]) -> String:
    if not o:
        return "none"
    return "some:" + o.value()


def ov(o: Optional[Bool]) -> String:
    if not o:
        return "none"
    return "some:" + bo(o.value())


def of(o: Optional[Float64]) -> String:
    if not o:
        return "none"
    return "some:" + fb(o.value())


def rc(r: Rect) -> String:
    return fb(r.x0) + " " + fb(r.y0) + " " + fb(r.x1) + " " + fb(r.y1)


def orc(o: Optional[Rect]) -> String:
    if not o:
        return "none"
    return "some:" + rc(o.value())


def tf(o: Optional[Affine]) -> String:
    if not o:
        return "none"
    var c = o.value().as_coeffs()
    return "some:" + fb(c[0]) + " " + fb(c[1]) + " " + fb(c[2]) + " " + fb(c[3]) + " " + fb(c[4]) + " " + fb(c[5])


def ids(v: List[NodeId]) -> String:
    var out = String("")
    for i in range(len(v)):
        if i > 0:
            out += ","
        out += String(v[i].value)
    return out


def ou(o: Optional[NodeId]) -> String:
    if not o:
        return "none"
    return "some:" + String(o.value().value)


def bytes(v: List[UInt8]) -> String:
    var out = String("")
    for i in range(len(v)):
        if i > 0:
            out += ","
        out += String(v[i])
    return out


def floats(v: Optional[List[Float32]]) -> String:
    if not v:
        return "none"
    var out = String("some:")
    var items = v.value().copy()
    for i in range(len(items)):
        if i > 0:
            out += ","
        out += String(items[i].to_bits[DType.uint32]())
    return out


def rn(r: Role) -> String:
    if r == Role.Unknown:
        return "unknown"
    if r == Role.TextRun:
        return "text_run"
    if r == Role.Cell:
        return "cell"
    if r == Role.Label:
        return "label"
    return "other"


def td(t: Optional[TextDirection]) -> String:
    if not t:
        return "none"
    var d = t.value()
    if d == TextDirection.LeftToRight:
        return "ltr"
    if d == TextDirection.RightToLeft:
        return "rtl"
    return "ttb"


def labels() -> List[String]:
    return ["", "Save", "Cancel file", "x"]


def roles() -> List[Role]:
    return [Role.Unknown, Role.TextRun, Role.Cell, Role.Label]


def tdirs() -> List[TextDirection]:
    return [TextDirection.LeftToRight, TextDirection.RightToLeft, TextDirection.TopToBottom]


def actions() -> List[Action]:
    return [
        Action.Click,
        Action.Focus,
        Action.Collapse,
        Action.Expand,
        Action.CustomAction,
        Action.Decrement,
        Action.Increment,
        Action.ReplaceSelectedText,
        Action.ScrollDown,
        Action.ScrollLeft,
        Action.ScrollRight,
        Action.ScrollUp,
        Action.ScrollIntoView,
        Action.ScrollToPoint,
        Action.SetScrollOffset,
        Action.SetTextSelection,
        Action.SetValue,
        Action.ShowContextMenu,
    ]


def main():
    var g = G(20260102)
    var ls = labels()
    var rs = roles()
    var tds = tdirs()
    var acts = actions()
    for _ in range(120):
        var node = new_node(rs[g.pick(4)])
        print("new_role " + rn(role(node)))
        for _ in range(40):
            var op = g.n() % 37
            if op == 0:
                set_label(node, ls[g.pick(4)])
                print("label " + ob(label(node)))
            elif op == 1:
                clear_label(node)
                print("label " + ob(label(node)))
            elif op == 2:
                set_value(node, ls[g.pick(4)])
                print("value " + ob(value(node)))
            elif op == 3:
                clear_value(node)
                print("value " + ob(value(node)))
            elif op == 4:
                var x0 = g.v()
                var y0 = g.v()
                var x1 = g.v()
                var y1 = g.v()
                set_bounds(node, Rect(x0, y0, x1, y1))
                print("bounds " + orc(bounds(node)))
            elif op == 5:
                clear_bounds(node)
                print("bounds " + orc(bounds(node)))
            elif op == 6:
                var b = g.n() % 2 == 0
                set_expanded(node, b)
                print("expanded " + ov(is_expanded(node)))
            elif op == 7:
                clear_expanded(node)
                print("expanded " + ov(is_expanded(node)))
            elif op == 8:
                var b = g.n() % 2 == 0
                set_selected(node, b)
                print("selected " + ov(is_selected(node)))
            elif op == 9:
                clear_selected(node)
                print("selected " + ov(is_selected(node)))
            elif op == 10:
                var k = g.pick(4)
                var v = List[NodeId]()
                for _ in range(k):
                    v.append(NodeId(g.n() % 9))
                set_children(node, v)
                print("children " + ids(children(node)))
            elif op == 11:
                var i = NodeId(g.n() % 9)
                push_child(node, i)
                print("children " + ids(children(node)))
            elif op == 12:
                clear_children(node)
                print("children " + ids(children(node)))
            elif op == 13:
                var t = tds[g.pick(3)]
                set_text_direction(node, t)
                print("text_direction " + td(text_direction(node)))
            elif op == 14:
                clear_text_direction(node)
                print("text_direction " + td(text_direction(node)))
            elif op == 15:
                var c0 = g.v()
                var c1 = g.v()
                var c2 = g.v()
                var c3 = g.v()
                var c4 = g.v()
                var c5 = g.v()
                set_transform(node, Affine(c0, c1, c2, c3, c4, c5))
                print("transform " + tf(transform(node)))
            elif op == 16:
                clear_transform(node)
                print("transform " + tf(transform(node)))
            elif op == 17:
                var i = NodeId(g.n() % 9)
                set_next_on_line(node, i)
                print("next_on_line " + ou(next_on_line(node)))
            elif op == 18:
                clear_next_on_line(node)
                print("next_on_line " + ou(next_on_line(node)))
            elif op == 19:
                set_disabled(node)
                print("disabled " + bo(is_disabled(node)))
            elif op == 20:
                clear_disabled(node)
                print("disabled " + bo(is_disabled(node)))
            elif op == 21:
                set_hidden(node)
                print("hidden " + bo(is_hidden(node)))
            elif op == 22:
                clear_hidden(node)
                print("hidden " + bo(is_hidden(node)))
            elif op == 23:
                set_multiline(node)
                print("multiline " + bo(is_multiline(node)))
            elif op == 24:
                clear_multiline(node)
                print("multiline " + bo(is_multiline(node)))
            elif op == 25:
                var a = acts[g.pick(18)]
                add_action(node, a)
                print("actions " + String(action_mask(node).bits) + " " + bo(supports_action(node, a)))
            elif op == 26:
                var a = acts[g.pick(18)]
                remove_action(node, a)
                print("actions " + String(action_mask(node).bits) + " " + bo(supports_action(node, a)))
            elif op == 27:
                clear_actions(node)
                print("actions " + String(action_mask(node).bits))
            elif op == 28:
                var r = rs[g.pick(4)]
                set_role(node, r)
                print("role " + rn(role(node)))
            elif op == 29:
                var k = g.pick(4)
                var v = List[UInt8]()
                for _ in range(k):
                    v.append(UInt8(g.n() % 256))
                set_character_lengths(node, v)
                print("character_lengths " + bytes(character_lengths(node)))
            elif op == 30:
                clear_character_lengths(node)
                print("character_lengths " + bytes(character_lengths(node)))
            elif op == 31:
                var k = g.pick(4)
                var v = List[Float32]()
                for _ in range(k):
                    v.append(Float32(g.v()))
                set_character_positions(node, v)
                print("character_positions " + floats(character_positions(node)))
            elif op == 32:
                clear_character_positions(node)
                print("character_positions " + floats(character_positions(node)))
            elif op == 33:
                set_description(node, ls[g.pick(4)])
                print("description " + ob(description(node)))
            elif op == 34:
                clear_description(node)
                print("description " + ob(description(node)))
            elif op == 35:
                var x = g.v()
                set_scroll_x(node, x)
                print("scroll_x " + of(scroll_x(node)))
            else:
                clear_scroll_x(node)
                print("scroll_x " + of(scroll_x(node)))
