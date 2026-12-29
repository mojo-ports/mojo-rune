# Golden driver for the tree store, node_ref and handler port (part 84.3, A1). Mirrors
# golden_rust.rs line for line: same generator, same draw order, same output format. Run by run.sh
# in this directory.
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import new_node, set_children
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


def main() raises:
    var roles = [Role.Window, Role.GenericContainer, Role.Button, Role.TextRun]
    var g = G(20260101)
    for ci in range(1200):
        var count = g.n() % 7 + 1
        # Child ids range past `count`, so some edges point at missing nodes.
        var universe = count + 2
        var nodes = List[Tuple[NodeId, Node]]()
        for id in range(count):
            var node = new_node(roles[Int(g.n() % 4)])
            var k = Int(g.n() % 5)
            var kids = List[NodeId]()
            for _ in range(k):
                kids.append(NodeId(g.n() % universe))
            set_children(node, kids)
            nodes.append((NodeId(id), node^))
        var root_id = NodeId(g.n() % count)
        var focus = NodeId(g.n() % universe)
        var host_focused = g.n() % 2 == 0
        var tree = A11yTree.new(
            TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(root_id)), TreeId.root(), focus, UpdateKind.Full),
            host_focused,
        )
        print("case " + String(ci) + " root " + String(root(tree).id().value) + " nodes " + String(tree.node_count()))
        for id in range(universe):
            var nid = NodeId(id)
            var found = node_by_id(tree, nid)
            if found:
                var n = found.value()
                var parent = String("-")
                var pa = n.parent_and_index()
                if pa:
                    parent = String(pa.value()[0].id().value) + "@" + String(pa.value()[1])
                var kids = String("")
                var first = True
                for c in n.children():
                    if not first:
                        kids += ","
                    first = False
                    kids += String(c.id().value)
                print("node " + String(id) + " parent " + parent + " children [" + kids + "]")
            else:
                print("node " + String(id) + " missing")
            var loc = tree.locate_node(nid)
            if loc:
                var pair = loc.value()
                print("locate " + String(id) + " " + String(pair[0].value) + " " + String(pair[1].value))
            else:
                print("locate " + String(id) + " none")
