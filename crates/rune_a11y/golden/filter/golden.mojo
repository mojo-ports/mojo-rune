# Golden driver for the filter port (part 84.3). Mirrors golden_rust.rs line for line: same
# generator, same draw order, same output format. Run by run.sh in this directory.
from std.collections import Optional

from rune_a11y.filter import FilterResult, common_filter, common_filter_with_root_exception, node_at_point
from rune_a11y.geometry import Point, Rect
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import new_node, set_bounds, set_children, set_clips_children, set_hidden
from rune_a11y.roles import Role
from rune_a11y.tree.node_ref import node_by_id, root
from rune_a11y.tree.store import A11yTree


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def code(f: FilterResult) -> String:
    if f == FilterResult.Include:
        return "I"
    if f == FilterResult.ExcludeNode:
        return "N"
    return "S"


def main() raises:
    var roles = [
        Role.Window, Role.Document, Role.RootWebArea, Role.ScrollView, Role.Feed,
        Role.Group, Role.GenericContainer, Role.Button, Role.TextRun, Role.List,
    ]
    var g = G(20260104)
    for ci in range(800):
        var count = g.n() % 9 + 2
        var nodes = List[Tuple[NodeId, Node]]()
        for id in range(count):
            var role = Role.Window
            if id != 0:
                role = roles[Int(g.n() % UInt64(len(roles)))]
            var node = new_node(role)
            var k = Int(g.n() % 4)
            var kids = List[NodeId]()
            for _ in range(k):
                var c = id + 1 + g.n() % (count - id)
                if c < count:
                    kids.append(NodeId(c))
            set_children(node, kids)
            if g.n() % 3 != 0:
                var x0 = Float64(g.n() % 30)
                var y0 = Float64(g.n() % 30)
                var w = Float64(g.n() % 25)
                var h = Float64(g.n() % 25)
                set_bounds(node, Rect(x0, y0, x0 + w, y0 + h))
            if g.n() % 3 == 0:
                set_clips_children(node)
            if g.n() % 9 == 0:
                set_hidden(node)
            nodes.append((NodeId(id), node^))
        var focus = NodeId(g.n() % count)
        var host = g.n() % 2 == 0
        var tree = A11yTree.new(
            TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), focus, UpdateKind.Full),
            host,
        )
        print("case " + String(ci) + " nodes " + String(tree.node_count()))
        for id in range(count):
            var n = node_by_id(tree, NodeId(id)).value()
            print("node " + String(id) + " " + code(common_filter(n)) + " " + code(common_filter_with_root_exception(n)))
        var rt = root(tree)
        for y in range(0, 60, 12):
            var line = "hit y" + String(y)
            for x in range(0, 60, 12):
                var hit = node_at_point(rt, Point(Float64(x), Float64(y)), common_filter)
                if hit:
                    line += " " + String(hit.value().id().value)
                else:
                    line += " -"
            print(line)
        if tree.node_count() == 0:
            print("empty")
