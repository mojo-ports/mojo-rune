// Golden printer for the tree store, node_ref and handler port (part 84.3, A1). Mounts the upstream
// rune-a11y geometry, roles, model, filter and tree modules unchanged (the sibling `mod` lines of
// model.rs, tree.rs and tree/tx.rs are rewritten to #[path] by run.sh, because a mounted file does
// not find its children by itself). Prints the root, every node's parent and children, and
// locate_node over random trees. Built and run by run.sh in this directory.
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
use tree::A11yTree;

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

fn main() {
    let roles = [Role::Window, Role::GenericContainer, Role::Button, Role::TextRun];
    let mut g = G(20260101);
    for case in 0..1200u64 {
        let count = g.n() % 7 + 1;
        // Child ids range past `count`, so some edges point at missing nodes.
        let universe = count + 2;
        let mut nodes = Vec::new();
        for id in 0..count {
            let mut node = Node::new(roles[(g.n() % 4) as usize]);
            let k = g.n() % 5;
            let kids: Vec<NodeId> = (0..k).map(|_| NodeId(g.n() % universe)).collect();
            node.set_children(kids);
            nodes.push((NodeId(id), node));
        }
        let root = NodeId(g.n() % count);
        let focus = NodeId(g.n() % universe);
        let host_focused = g.n() % 2 == 0;
        let tree = A11yTree::new(
            TreeUpdate {
                nodes,
                tree: Some(TreeInfo::new(root)),
                tree_id: TreeId::ROOT,
                focus,
                kind: UpdateKind::Full,
            },
            host_focused,
        );
        println!("case {} root {} nodes {}", case, tree.root().id().0, tree.node_count());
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
            match tree.locate_node(nid) {
                Some((i, t)) => println!("locate {} {} {}", id, i.0, t.0),
                None => println!("locate {} none", id),
            }
        }
    }
}
