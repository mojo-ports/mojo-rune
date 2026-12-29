# Golden driver for the transaction engine (part 84.9, P13). Mirrors golden_rust.rs line for line:
# same generator, same draw order, same output format. Run by run.sh in this directory.
from rune_a11y.geometry import Rect
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import new_node, set_bounds, set_children, set_label
from rune_a11y.roles import Role
from rune_a11y.tree.node_ref import focus, node_by_id
from rune_a11y.tree.store import A11yTree
from rune_a11y.tree.tx.mod import DetachMode, TreeTx, TreeTxBody, TxChange, transact


struct G(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def n(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


struct Op(Copyable, Movable):
    var kind: UInt64
    var id: UInt64
    var role: Int
    var kids: List[UInt64]
    var label: Int
    var bounds: List[Float64]
    var print: UInt64
    var pass_no: UInt32
    var skip: Bool

    def __init__(
        out self,
        kind: UInt64,
        id: UInt64,
        role: Int,
        var kids: List[UInt64],
        label: Int,
        var bounds: List[Float64],
        print: UInt64,
        pass_no: UInt32,
        skip: Bool,
    ):
        self.kind = kind
        self.id = id
        self.role = role
        self.kids = kids^
        self.label = label
        self.bounds = bounds^
        self.print = print
        self.pass_no = pass_no
        self.skip = skip


struct OpBody(TreeTxBody, Copyable, Movable):
    var ops: List[Op]
    var roles: List[Role]
    var labels: List[String]

    def __init__(out self, var ops: List[Op]):
        self.ops = ops^
        self.roles = [Role.Window, Role.GenericContainer, Role.Button, Role.TextRun]
        self.labels = List[String]()
        self.labels.append("")
        self.labels.append("a")
        self.labels.append("b")

    def run(mut self, mut tx: TreeTx) raises:
        for i in range(len(self.ops)):
            var op = self.ops[i].copy()
            if op.kind == 0 or op.kind == 1:
                var node = new_node(self.roles[op.role])
                var kids = List[NodeId]()
                for k in op.kids:
                    kids.append(NodeId(k))
                set_children(node, kids)
                if op.label != 0:
                    set_label(node, self.labels[op.label])
                set_bounds(node, Rect(op.bounds[0], op.bounds[1], op.bounds[2], op.bounds[3]))
                _ = tx.upsert(NodeId(op.id), node^, op.print, op.pass_no, op.skip)
            elif op.kind == 2:
                _ = tx.remove_known(NodeId(op.id))
            elif op.kind == 3:
                _ = tx.mark_pass(NodeId(op.id), op.pass_no)
            else:
                _ = tx.set_print_and_pass(NodeId(op.id), op.print, op.pass_no)


def _opt_id(v: Optional[NodeId]) -> String:
    if v:
        return String(v.value().value)
    return String("-")


def main() raises:
    var g = G(20260101)
    for ci in range(1200):
        var count = g.n() % 7 + 1
        # Child ids range past `count`, so some edges point at missing nodes.
        var universe = count + 2
        var nodes = List[Tuple[NodeId, Node]]()
        var roles = [Role.Window, Role.GenericContainer, Role.Button, Role.TextRun]
        for id in range(count):
            var node = new_node(roles[Int(g.n() % 4)])
            var k = Int(g.n() % 5)
            var kids = List[NodeId]()
            for _ in range(k):
                kids.append(NodeId(g.n() % universe))
            set_children(node, kids)
            nodes.append((NodeId(id), node^))
        var root_id = NodeId(g.n() % count)
        var focus0 = NodeId(g.n() % universe)
        var host_focused = g.n() % 2 == 0
        var tree = A11yTree.new(
            TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(root_id)), TreeId.root(), focus0, UpdateKind.Full),
            host_focused,
        )
        var nops = Int(g.n() % 4 + 1)
        var ops = List[Op]()
        for _ in range(nops):
            var kind = g.n() % 5
            var id = g.n() % universe
            var role = Int(g.n() % 4)
            var kn = Int(g.n() % 4)
            var kids = List[UInt64]()
            for _ in range(kn):
                kids.append(g.n() % universe)
            var label = Int(g.n() % 3)
            var bounds = List[Float64]()
            bounds.append(Float64(g.n() % 4))
            bounds.append(Float64(g.n() % 4))
            bounds.append(Float64(g.n() % 4 + 4))
            bounds.append(Float64(g.n() % 4 + 4))
            var print = g.n() % 3
            var pass_no = UInt32(g.n() % 2)
            var skip = g.n() % 2 == 0
            ops.append(Op(kind, id, role, kids^, label, bounds^, print, pass_no, skip))
        var kind_draw = g.n() % 3
        var kind = UpdateKind.ScrolledOnly if kind_draw == 1 else UpdateKind.Incremental
        var detach = DetachMode(DetachMode.AUTO) if g.n() % 2 == 0 else DetachMode(DetachMode.EXPLICIT)
        var new_focus = NodeId(g.n() % universe)
        var body = OpBody(ops^)
        var result = transact(tree, kind, detach, new_focus, body)
        print("case " + String(ci) + " nodes " + String(tree.node_count()))
        for c in result.changes:
            if c.kind == TxChange.ADDED:
                print("add " + String(c.id.value))
            elif c.kind == TxChange.UPDATED:
                print("upd " + String(c.id.value) + " " + String(c.flags.bits))
            else:
                print("rem " + String(c.id.value))
        if result.focus_moved:
            print("focus " + _opt_id(result.focus_old) + " " + _opt_id(result.focus_new))
        var cur = focus(tree)
        var fid = String("-")
        if cur:
            fid = String(cur.value().id().value)
        print("root " + String(root_id.value) + " focus " + fid)
        for id in range(universe):
            var nid = NodeId(id)
            var found = node_by_id(tree, nid)
            if found:
                var n = found.value()
                var parent = String("-")
                var pa = n.parent_and_index()
                if pa:
                    parent = String(pa.value()[0].id().value) + "@" + String(pa.value()[1])
                var kids_s = String("")
                var first = True
                for c in n.children():
                    if not first:
                        kids_s += ","
                    first = False
                    kids_s += String(c.id().value)
                print("node " + String(id) + " parent " + parent + " children [" + kids_s + "]")
            else:
                print("node " + String(id) + " missing")
