# Golden driver for the model port (step 84.2). Mirrors golden_rust.rs line for line: same generator,
# same call order, same output format. Run by run.sh in this directory.
from rune_a11y.geometry import Rect
from rune_a11y.model.mod import ActionMask, Node, NodeFlags, NodeId, TextDirection, TreeId, TreeInfo
from rune_a11y.roles import Action, Role


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def bo(x: Bool) -> String:
    return "1" if x else "0"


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


def roles() -> List[Role]:
    return [Role.Unknown, Role.TextRun, Role.Cell, Role.Label]


def main():
    var g = G(20260101)
    var acts = actions()
    var rs = roles()
    for _ in range(300):
        var a = NodeId(g.n() % 5)
        var b = NodeId(g.n() % 5)
        print("nodeid_eq " + bo(a == b))
        print("nodeid_val " + String(a.value))

        var t = TreeId(UInt32(g.n() % 3))
        print("treeid_root " + bo(t == TreeId.root()) + " " + String(t.value))

        var info = TreeInfo.new(a)
        print("treeinfo_eq " + bo(info == TreeInfo.new(b)) + " " + String(info.root.value))

        var fb = UInt32(g.n() % 65536)
        var f = NodeFlags(fb)
        for i in range(16):
            var bit = UInt32(1) << UInt32(i)
            if g.n() % 2 == 0:
                f.set(bit)
            else:
                f.clear(bit)
            print("flag_has " + String(i) + " " + bo(f.has(bit)))
        print("flags " + String(f.bits))

        var m = ActionMask(UInt32(g.n() % 262144))
        for i in range(len(acts)):
            var r = g.n() % 3
            if r == 0:
                m.insert(acts[i])
            elif r == 1:
                m.remove(acts[i])
            print("mask_has " + String(i) + " " + bo(m.contains(acts[i])))
        print("mask " + String(m.bits))

        var n1 = Node()
        var n2 = Node()
        n2.role = rs[Int(g.n() % 4)]
        print("node_role_eq " + bo(n1.role == n2.role))
        print("node_eq " + bo(n1 == n2))
        print("node_eq_geom " + bo(n1.eq_ignoring_geometry(n2)))
        if g.n() % 2 == 0:
            n2.bounds = Rect(1.0, 2.0, 3.0, 4.0)
        print("node_eq_after_bounds " + bo(n1 == n2))
        print("node_eq_geom_after_bounds " + bo(n1.eq_ignoring_geometry(n2)))
        if g.n() % 2 == 0:
            n2.text_direction = TextDirection.RightToLeft
        n2.children = [NodeId(g.n() % 7)]
        n2.flags = NodeFlags(UInt32(g.n() % 65536))
        n2.actions = ActionMask(UInt32(g.n() % 262144))
        print("node_children " + String(len(n2.children)))
        print("node_flags " + String(n2.flags.bits))
        print("node_actions " + String(n2.actions.bits))
        print("node_eq_self " + bo(n2 == n2.copy()))
