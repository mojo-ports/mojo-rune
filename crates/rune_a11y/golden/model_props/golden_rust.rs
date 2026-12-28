// Golden printer for the model/props port (step 84.7, merged into 84.2). Includes upstream geometry.rs,
// roles.rs and model.rs (with model/props.rs) unchanged. run.sh copies model.rs and patches only the
// path of its `mod props;` line, so the upstream tree is never edited. Each generated step applies one
// setter, pusher, clearer or flag/action operation and prints the matching getter. Output format mirrors
// golden.mojo line for line.
#![allow(dead_code, unused)]

#[path = "@REPO@/upstream/src/crates/rune-a11y/src/geometry.rs"]
mod geometry;

#[path = "@REPO@/upstream/src/crates/rune-a11y/src/roles.rs"]
mod roles;

mod model;

use geometry::{Affine, Rect};
use model::{Node, NodeId};
use roles::{Action, Role, TextDirection};

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }

    fn v(&mut self) -> f64 {
        ((self.n() % 4001) as f64 - 2000.0) / 16.0
    }

    fn pick(&mut self, len: usize) -> usize {
        (self.n() % len as u64) as usize
    }
}

fn bo(x: bool) -> String {
    if x { "1".to_string() } else { "0".to_string() }
}

fn fb(x: f64) -> String {
    x.to_bits().to_string()
}

fn ob(o: Option<&str>) -> String {
    match o {
        None => "none".to_string(),
        Some(s) => format!("some:{}", s),
    }
}

fn ov(o: Option<bool>) -> String {
    match o {
        None => "none".to_string(),
        Some(b) => format!("some:{}", bo(b)),
    }
}

fn of(o: Option<f64>) -> String {
    match o {
        None => "none".to_string(),
        Some(x) => format!("some:{}", fb(x)),
    }
}

fn rc(r: Rect) -> String {
    format!("{} {} {} {}", fb(r.x0), fb(r.y0), fb(r.x1), fb(r.y1))
}

fn orc(o: Option<Rect>) -> String {
    match o {
        None => "none".to_string(),
        Some(r) => format!("some:{}", rc(r)),
    }
}

fn tf(o: Option<&Affine>) -> String {
    match o {
        None => "none".to_string(),
        Some(a) => {
            let c = a.as_coeffs();
            format!("some:{} {} {} {} {} {}", fb(c[0]), fb(c[1]), fb(c[2]), fb(c[3]), fb(c[4]), fb(c[5]))
        }
    }
}

fn ids(v: &[NodeId]) -> String {
    v.iter().map(|i| i.0.to_string()).collect::<Vec<_>>().join(",")
}

fn ou(o: Option<NodeId>) -> String {
    match o {
        None => "none".to_string(),
        Some(i) => format!("some:{}", i.0),
    }
}

fn bytes(v: &[u8]) -> String {
    v.iter().map(|b| b.to_string()).collect::<Vec<_>>().join(",")
}

fn floats(v: Option<&[f32]>) -> String {
    match v {
        None => "none".to_string(),
        Some(v) => format!("some:{}", v.iter().map(|f| f.to_bits().to_string()).collect::<Vec<_>>().join(",")),
    }
}

fn rn(r: Role) -> &'static str {
    match r {
        Role::Unknown => "unknown",
        Role::TextRun => "text_run",
        Role::Cell => "cell",
        Role::Label => "label",
        _ => "other",
    }
}

fn td(t: Option<TextDirection>) -> String {
    match t {
        None => "none".to_string(),
        Some(TextDirection::LeftToRight) => "ltr".to_string(),
        Some(TextDirection::RightToLeft) => "rtl".to_string(),
        Some(_) => "ttb".to_string(),
    }
}

const LABELS: [&str; 4] = ["", "Save", "Cancel file", "x"];
const ROLES: [Role; 4] = [Role::Unknown, Role::TextRun, Role::Cell, Role::Label];
const TDIRS: [TextDirection; 3] = [TextDirection::LeftToRight, TextDirection::RightToLeft, TextDirection::TopToBottom];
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

fn main() {
    let mut g = G(20260102);
    for _ in 0..120 {
        let mut node = Node::new(ROLES[g.pick(4)]);
        println!("new_role {}", rn(node.role()));
        for _ in 0..40 {
            let op = g.n() % 37;
            match op {
                0 => {
                    let s = LABELS[g.pick(4)];
                    node.set_label(s);
                    println!("label {}", ob(node.label()));
                }
                1 => {
                    node.clear_label();
                    println!("label {}", ob(node.label()));
                }
                2 => {
                    let s = LABELS[g.pick(4)];
                    node.set_value(s);
                    println!("value {}", ob(node.value()));
                }
                3 => {
                    node.clear_value();
                    println!("value {}", ob(node.value()));
                }
                4 => {
                    let r = Rect::new(g.v(), g.v(), g.v(), g.v());
                    node.set_bounds(r);
                    println!("bounds {}", orc(node.bounds()));
                }
                5 => {
                    node.clear_bounds();
                    println!("bounds {}", orc(node.bounds()));
                }
                6 => {
                    let b = g.n() % 2 == 0;
                    node.set_expanded(b);
                    println!("expanded {}", ov(node.is_expanded()));
                }
                7 => {
                    node.clear_expanded();
                    println!("expanded {}", ov(node.is_expanded()));
                }
                8 => {
                    let b = g.n() % 2 == 0;
                    node.set_selected(b);
                    println!("selected {}", ov(node.is_selected()));
                }
                9 => {
                    node.clear_selected();
                    println!("selected {}", ov(node.is_selected()));
                }
                10 => {
                    let k = g.pick(4);
                    let v: Vec<NodeId> = (0..k).map(|_| NodeId(g.n() % 9)).collect();
                    node.set_children(v);
                    println!("children {}", ids(node.children()));
                }
                11 => {
                    let i = NodeId(g.n() % 9);
                    node.push_child(i);
                    println!("children {}", ids(node.children()));
                }
                12 => {
                    node.clear_children();
                    println!("children {}", ids(node.children()));
                }
                13 => {
                    let t = TDIRS[g.pick(3)];
                    node.set_text_direction(t);
                    println!("text_direction {}", td(node.text_direction()));
                }
                14 => {
                    node.clear_text_direction();
                    println!("text_direction {}", td(node.text_direction()));
                }
                15 => {
                    let c = [g.v(), g.v(), g.v(), g.v(), g.v(), g.v()];
                    node.set_transform(Affine::new(c));
                    println!("transform {}", tf(node.transform()));
                }
                16 => {
                    node.clear_transform();
                    println!("transform {}", tf(node.transform()));
                }
                17 => {
                    let i = NodeId(g.n() % 9);
                    node.set_next_on_line(i);
                    println!("next_on_line {}", ou(node.next_on_line()));
                }
                18 => {
                    node.clear_next_on_line();
                    println!("next_on_line {}", ou(node.next_on_line()));
                }
                19 => {
                    node.set_disabled();
                    println!("disabled {}", bo(node.is_disabled()));
                }
                20 => {
                    node.clear_disabled();
                    println!("disabled {}", bo(node.is_disabled()));
                }
                21 => {
                    node.set_hidden();
                    println!("hidden {}", bo(node.is_hidden()));
                }
                22 => {
                    node.clear_hidden();
                    println!("hidden {}", bo(node.is_hidden()));
                }
                23 => {
                    node.set_multiline();
                    println!("multiline {}", bo(node.is_multiline()));
                }
                24 => {
                    node.clear_multiline();
                    println!("multiline {}", bo(node.is_multiline()));
                }
                25 => {
                    let a = ACTIONS[g.pick(18)];
                    node.add_action(a);
                    println!("actions {} {}", node.action_mask().0, bo(node.supports_action(a)));
                }
                26 => {
                    let a = ACTIONS[g.pick(18)];
                    node.remove_action(a);
                    println!("actions {} {}", node.action_mask().0, bo(node.supports_action(a)));
                }
                27 => {
                    node.clear_actions();
                    println!("actions {}", node.action_mask().0);
                }
                28 => {
                    let r = ROLES[g.pick(4)];
                    node.set_role(r);
                    println!("role {}", rn(node.role()));
                }
                29 => {
                    let k = g.pick(4);
                    let v: Vec<u8> = (0..k).map(|_| (g.n() % 256) as u8).collect();
                    node.set_character_lengths(v);
                    println!("character_lengths {}", bytes(node.character_lengths()));
                }
                30 => {
                    node.clear_character_lengths();
                    println!("character_lengths {}", bytes(node.character_lengths()));
                }
                31 => {
                    let k = g.pick(4);
                    let v: Vec<f32> = (0..k).map(|_| g.v() as f32).collect();
                    node.set_character_positions(v);
                    println!("character_positions {}", floats(node.character_positions()));
                }
                32 => {
                    node.clear_character_positions();
                    println!("character_positions {}", floats(node.character_positions()));
                }
                33 => {
                    let s = LABELS[g.pick(4)];
                    node.set_description(s);
                    println!("description {}", ob(node.description()));
                }
                34 => {
                    node.clear_description();
                    println!("description {}", ob(node.description()));
                }
                35 => {
                    let x = g.v();
                    node.set_scroll_x(x);
                    println!("scroll_x {}", of(node.scroll_x()));
                }
                _ => {
                    node.clear_scroll_x();
                    println!("scroll_x {}", of(node.scroll_x()));
                }
            }
        }
    }
}
