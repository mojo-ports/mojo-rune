// Golden printer for the transaction engine (part 84.9, P13). Mounts the upstream rune-a11y geometry,
// roles, model, filter and tree modules unchanged (the sibling `mod` lines of model.rs, tree.rs and
// tree/tx.rs are rewritten to #[path] by run.sh). Runs random transactions through
// A11yTree::transact and prints the delivered callbacks, the focus change, and the final tree.
// Built and run by run.sh in this directory.
#![allow(dead_code, unused)]

#[path = "@SRC@/geometry.rs"]
mod geometry;
#[path = "@SRC@/roles.rs"]
mod roles;
#[path = "@TMP@/model.rs"]
mod model;
#[path = "@SRC@/filter.rs"]
mod filter;
#[path = "@TMP@/tree.rs"]
mod tree;

use model::{Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind};
use roles::Role;
use tree::{A11yTree, BridgeChangeHandler, ChangeFlags, DetachMode, NodeRef, TreeTx};

// The text-range methods of NodeRef live in the text part (text/node.rs), which this golden does
// not mount. They are never reached by the printed queries, so they are stubbed here.
pub(crate) struct StubRange;

impl StubRange {
    pub(crate) fn write_text(&self, _w: &mut dyn std::fmt::Write) -> std::fmt::Result {
        Ok(())
    }
}

impl<'a> tree::NodeRef<'a> {
    pub(crate) fn supports_text_ranges(&self) -> bool {
        false
    }
    pub(crate) fn text_runs_need_masking(&self) -> bool {
        false
    }
    pub(crate) fn text_runs(&self) -> std::iter::Empty<tree::NodeRef<'a>> {
        std::iter::empty()
    }
    pub(crate) fn document_range(&self) -> StubRange {
        StubRange
    }
}

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

const ROLES: [Role; 4] = [Role::Window, Role::GenericContainer, Role::Button, Role::TextRun];
const LABELS: [&str; 3] = ["", "a", "b"];

#[derive(Clone)]
struct Op {
    kind: u64,
    id: u64,
    role: usize,
    kids: Vec<u64>,
    label: usize,
    bounds: [f64; 4],
    print: u64,
    pass: u32,
    skip: bool,
}

struct Recorder(Vec<String>);

fn fmt_opt(n: Option<&NodeRef<'_>>) -> String {
    match n {
        Some(n) => n.id().0.to_string(),
        None => "-".to_string(),
    }
}

impl BridgeChangeHandler for Recorder {
    fn node_added(&mut self, node: &NodeRef<'_>) {
        self.0.push(format!("add {}", node.id().0));
    }
    fn node_updated(&mut self, _old: &NodeRef<'_>, new: &NodeRef<'_>, flags: ChangeFlags) {
        self.0.push(format!("upd {} {}", new.id().0, flags.0));
    }
    fn focus_moved(&mut self, old: Option<&NodeRef<'_>>, new: Option<&NodeRef<'_>>) {
        self.0.push(format!("focus {} {}", fmt_opt(old), fmt_opt(new)));
    }
    fn node_removed(&mut self, node: &NodeRef<'_>) {
        self.0.push(format!("rem {}", node.id().0));
    }
}

fn apply(tx: &mut TreeTx<'_>, op: &Op) {
    match op.kind {
        0 | 1 => {
            let mut node = Node::new(ROLES[op.role]);
            node.set_children(op.kids.iter().map(|&k| NodeId(k)).collect::<Vec<_>>());
            if op.label != 0 {
                node.set_label(LABELS[op.label]);
            }
            node.set_bounds(geometry::Rect::new(op.bounds[0], op.bounds[1], op.bounds[2], op.bounds[3]));
            tx.upsert(NodeId(op.id), node, op.print, op.pass, op.skip);
        }
        2 => {
            tx.remove_known(NodeId(op.id));
        }
        3 => {
            tx.mark_pass(NodeId(op.id), op.pass);
        }
        _ => {
            tx.set_print_and_pass(NodeId(op.id), op.print, op.pass);
        }
    }
}

fn main() {
    let mut g = G(20260101);
    for case in 0..1200u64 {
        let count = g.n() % 7 + 1;
        // Child ids range past `count`, so some edges point at missing nodes.
        let universe = count + 2;
        let mut nodes = Vec::new();
        for id in 0..count {
            let mut node = Node::new(ROLES[(g.n() % 4) as usize]);
            let k = g.n() % 5;
            let kids: Vec<NodeId> = (0..k).map(|_| NodeId(g.n() % universe)).collect();
            node.set_children(kids);
            nodes.push((NodeId(id), node));
        }
        let root = NodeId(g.n() % count);
        let focus0 = NodeId(g.n() % universe);
        let host_focused = g.n() % 2 == 0;
        let mut tree = A11yTree::new(
            TreeUpdate {
                nodes,
                tree: Some(TreeInfo::new(root)),
                tree_id: TreeId::ROOT,
                focus: focus0,
                kind: UpdateKind::Full,
            },
            host_focused,
        );
        let nops = g.n() % 4 + 1;
        let mut ops = Vec::new();
        for _ in 0..nops {
            let kind = g.n() % 5;
            let id = g.n() % universe;
            let role = (g.n() % 4) as usize;
            let kn = g.n() % 4;
            let kids: Vec<u64> = (0..kn).map(|_| g.n() % universe).collect();
            let label = (g.n() % 3) as usize;
            let bounds = [
                (g.n() % 4) as f64,
                (g.n() % 4) as f64,
                (g.n() % 4 + 4) as f64,
                (g.n() % 4 + 4) as f64,
            ];
            let print = g.n() % 3;
            let pass = (g.n() % 2) as u32;
            let skip = g.n() % 2 == 0;
            ops.push(Op { kind, id, role, kids, label, bounds, print, pass, skip });
        }
        let kind = if g.n() % 3 == 1 { UpdateKind::ScrolledOnly } else { UpdateKind::Incremental };
        let detach = if g.n() % 2 == 0 { DetachMode::Auto } else { DetachMode::Explicit };
        let new_focus = NodeId(g.n() % universe);
        let mut rec = Recorder(Vec::new());
        tree.transact(kind, detach, new_focus, |tx| {
            for op in &ops {
                apply(tx, op);
            }
        }, &mut rec);
        println!("case {} nodes {}", case, tree.node_count());
        for line in &rec.0 {
            println!("{}", line);
        }
        println!("root {} focus {}", root.0, fmt_opt(tree.focus().as_ref()));
        for id in 0..universe {
            let nid = NodeId(id);
            match tree.node_by_id(nid) {
                Some(n) => {
                    let parent = match n.parent_and_index() {
                        Some((p, i)) => format!("{}@{}", p.id().0, i),
                        None => "-".to_string(),
                    };
                    let kids: Vec<String> = n.children().map(|c| c.id().0.to_string()).collect();
                    println!("node {} parent {} children [{}]", id, parent, kids.join(","));
                }
                None => println!("node {} missing", id),
            }
        }
    }
}
