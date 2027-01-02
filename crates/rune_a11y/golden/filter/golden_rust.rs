// Golden printer for the filter port (part 84.3): filter.rs, including the hit test that lives there
// in the Mojo port. Mounts the upstream rune-a11y geometry, roles, model, filter and tree modules
// unchanged (sibling `mod` lines are rewritten to #[path] by run.sh). Prints common_filter and
// common_filter_with_root_exception for every node of random trees and node_at_point over a grid.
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

use filter::{FilterResult, common_filter, common_filter_with_root_exception};
use geometry::{Point, Rect};
use model::{Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind};
use roles::Role;
use tree::A11yTree;

// The text-range methods of NodeRef live in the text part, which this golden does not mount. They
// are never reached by the printed queries, so they are stubbed here.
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

fn code(f: FilterResult) -> &'static str {
    match f {
        FilterResult::Include => "I",
        FilterResult::ExcludeNode => "N",
        FilterResult::ExcludeSubtree => "S",
    }
}

fn main() {
    let roles = [
        Role::Window, Role::Document, Role::RootWebArea, Role::ScrollView, Role::Feed,
        Role::Group, Role::GenericContainer, Role::Button, Role::TextRun, Role::List,
    ];
    let mut g = G(20260104);
    for case in 0..800u64 {
        let count = g.n() % 9 + 2;
        let mut nodes = Vec::new();
        for id in 0..count {
            let role = if id == 0 { Role::Window } else { roles[(g.n() % roles.len() as u64) as usize] };
            let mut node = Node::new(role);
            let k = g.n() % 4;
            let kids: Vec<NodeId> = (0..k)
                .map(|_| NodeId(id + 1 + g.n() % (count - id)))
                .filter(|c| c.0 < count)
                .collect();
            node.set_children(kids);
            if g.n() % 3 != 0 {
                let x0 = (g.n() % 30) as f64;
                let y0 = (g.n() % 30) as f64;
                let w = (g.n() % 25) as f64;
                let h = (g.n() % 25) as f64;
                node.set_bounds(Rect::new(x0, y0, x0 + w, y0 + h));
            }
            if g.n() % 3 == 0 {
                node.set_clips_children();
            }
            if g.n() % 9 == 0 {
                node.set_hidden();
            }
            nodes.push((NodeId(id), node));
        }
        let focus = NodeId(g.n() % count);
        let tree = A11yTree::new(
            TreeUpdate {
                nodes,
                tree: Some(TreeInfo::new(NodeId(0))),
                tree_id: TreeId::ROOT,
                focus,
                kind: UpdateKind::Full,
            },
            g.n() % 2 == 0,
        );
        println!("case {} nodes {}", case, tree.node_count());
        for id in 0..count {
            let n = tree.node_by_id(NodeId(id)).unwrap();
            println!(
                "node {} {} {}",
                id,
                code(common_filter(&n)),
                code(common_filter_with_root_exception(&n))
            );
        }
        let root = tree.root();
        for y in (0..60).step_by(12) {
            let mut line = format!("hit y{}", y);
            for x in (0..60).step_by(12) {
                match root.node_at_point(Point::new(x as f64, y as f64), &common_filter) {
                    Some(n) => line += &format!(" {}", n.id().0),
                    None => line += " -",
                }
            }
            println!("{}", line);
        }
    }
}
