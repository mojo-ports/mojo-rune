// Golden printer for the model port (step 84.2). Includes upstream geometry.rs, roles.rs and model.rs
// (with model/props.rs) unchanged, and prints id, flag, action-mask and node-equality results over
// generated inputs. run.sh copies model.rs and patches only the path of its `mod props;` line, so the
// upstream tree is never edited. Output format mirrors golden.mojo line for line.
#![allow(dead_code, unused)]

#[path = "@REPO@/upstream/src/crates/rune-a11y/src/geometry.rs"]
mod geometry;

#[path = "@REPO@/upstream/src/crates/rune-a11y/src/roles.rs"]
mod roles;

mod model;

use geometry::Rect;
use model::{ActionMask, Node, NodeFlags, NodeId, TreeId, TreeInfo};
use roles::{Action, Role, TextDirection};

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

fn bo(x: bool) -> String {
    if x { "1".to_string() } else { "0".to_string() }
}

const ACTIONS: [Action; 18] = [
    Action::Click,
    Action::Focus,
    Action::Collapse,
    Action::Expand,
    Action::CustomAction,
    Action::Decrement,
    Action::Increment,
    Action::ReplaceSelectedText,
    Action::ScrollDown,
    Action::ScrollLeft,
    Action::ScrollRight,
    Action::ScrollUp,
    Action::ScrollIntoView,
    Action::ScrollToPoint,
    Action::SetScrollOffset,
    Action::SetTextSelection,
    Action::SetValue,
    Action::ShowContextMenu,
];

const ROLES: [Role; 4] = [Role::Unknown, Role::TextRun, Role::Cell, Role::Label];

fn main() {
    let mut g = G(20260101);
    for _ in 0..300 {
        let a = NodeId(g.n() % 5);
        let b = NodeId(g.n() % 5);
        println!("nodeid_eq {}", bo(a == b));
        println!("nodeid_val {}", a.0);

        let t = TreeId((g.n() % 3) as u32);
        println!("treeid_root {} {}", bo(t == TreeId::ROOT), t.0);

        let info = TreeInfo::new(a);
        println!("treeinfo_eq {} {}", bo(info == TreeInfo::new(b)), info.root.0);

        let fb = (g.n() % 65536) as u32;
        let mut f = NodeFlags(fb);
        for i in 0..16u32 {
            let bit = 1u32 << i;
            if g.n() % 2 == 0 {
                f.set(bit);
            } else {
                f.clear(bit);
            }
            println!("flag_has {} {}", i, bo(f.has(bit)));
        }
        println!("flags {}", f.0);

        let mut m = ActionMask((g.n() % 262144) as u32);
        for i in 0..ACTIONS.len() {
            let r = g.n() % 3;
            if r == 0 {
                m.insert(ACTIONS[i]);
            } else if r == 1 {
                m.remove(ACTIONS[i]);
            }
            println!("mask_has {} {}", i, bo(m.contains(ACTIONS[i])));
        }
        println!("mask {}", m.0);

        let n1 = Node::default();
        let mut n2 = Node::default();
        n2.role = ROLES[(g.n() % 4) as usize];
        println!("node_role_eq {}", bo(n1.role == n2.role));
        println!("node_eq {}", bo(n1 == n2));
        println!("node_eq_geom {}", bo(n1.eq_ignoring_geometry(&n2)));
        if g.n() % 2 == 0 {
            n2.bounds = Rect {
                x0: 1.0,
                y0: 2.0,
                x1: 3.0,
                y1: 4.0,
            };
        }
        println!("node_eq_after_bounds {}", bo(n1 == n2));
        println!("node_eq_geom_after_bounds {}", bo(n1.eq_ignoring_geometry(&n2)));
        if g.n() % 2 == 0 {
            n2.text_direction = Some(TextDirection::RightToLeft);
        }
        n2.children = vec![NodeId(g.n() % 7)];
        n2.flags = NodeFlags((g.n() % 65536) as u32);
        n2.actions = ActionMask((g.n() % 262144) as u32);
        println!("node_children {}", n2.children.len());
        println!("node_flags {}", n2.flags.0);
        println!("node_actions {}", n2.actions.0);
        println!("node_eq_self {}", bo(n2 == n2.clone()));
    }
}
