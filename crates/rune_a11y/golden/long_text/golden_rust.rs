// Golden printer for the long-text port (part 84.5): long_text.rs and long_text/drawn.rs. Mounts the
// upstream rune-a11y geometry, roles, model, filter, tree, text and long_text modules unchanged
// (sibling `mod` lines are rewritten to #[path] by run.sh). Prints byte/UTF-16/USV conversions and
// unit navigation over random strings (including one past the 64 KiB checkpoint stride), and the
// drawn-line queries over random `\x1frune-lines` boxes. Built and run by run.sh in this directory.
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
#[path = "@TMP@/text.rs"]
mod text;
#[path = "@TMP@/long_text.rs"]
mod long_text;

use long_text::{Text, Unit, long_text, long_text_selection, drawn_state, spelling_run_at, is_visual_line_end, spelling_spans, drawn_lines, content_key, page_start_at, page_next_at, page_prev_at};
use model::{Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind};
use roles::Role;
use tree::A11yTree;

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

const UNITS: [Unit; 5] = [Unit::Character, Unit::Word, Unit::Line, Unit::Paragraph, Unit::Document];

fn opt(o: Option<usize>) -> String {
    match o {
        Some(v) => v.to_string(),
        None => "none".to_string(),
    }
}

fn probe(t: Text<'_>, i: usize, key: u64) {
    let mut line = format!(
        "off {} u{} s{} fu{} fs{} cu{}",
        i,
        t.utf16_with(i, key),
        t.usv_with(i, key),
        t.from_utf16_with(i, key),
        t.from_usv_with(i, key),
        opt(t.checked_from_usv_with(i, key)),
    );
    let span = t.utf16_span_with(i / 2, i, key);
    let uspan = t.usv_span_with(i / 2, i, key);
    line += &format!(" sp{},{} up{},{}", span.0, span.1, uspan.0, uspan.1);
    for unit in UNITS {
        line += &format!(
            " | {} {} {} {}",
            t.is_start(i, unit),
            t.start_of(i, unit),
            t.next(i, unit),
            t.prev(i, unit)
        );
    }
    println!("{}", line);
}

fn main() {
    let pool = ["ab cd\n", "\u{e9} \u{fc}", "\u{65e5}\u{672c}\u{8a9e} ", "\u{1f600}", "\n\n", "  word.", "x", "tab\there", "a\r\nb", "", "end"];
    let mut g = G(20260103);
    for case in 0..60u64 {
        let parts = g.n() % 9;
        let mut s = String::new();
        for _ in 0..parts {
            s.push_str(pool[(g.n() % pool.len() as u64) as usize]);
        }
        let t = Text(&s);
        println!("text {} len {} {:?}", case, t.len(), s);
        println!("usvcount {} {}", t.usv_count_with(0), t.usv_count_with(5));
        for i in 0..=t.len() + 2 {
            probe(t, i, if case % 2 == 0 { 0 } else { 7 });
            println!("slice {} {:?} {}", i, t.slice(i / 2, i), t.clamp(i));
        }
    }
    // One string past the 64 KiB checkpoint stride.
    let mut big = String::new();
    let mut k = 0u64;
    while big.len() < 150_000 {
        big.push_str(pool[(k % pool.len() as u64) as usize]);
        big.push_str(&k.to_string());
        k += 1;
    }
    let t = Text(&big);
    println!("big len {} usv {}", t.len(), t.usv_count_with(42));
    for &i in &[0usize, 1, 65535, 65536, 65537, 70000, 131071, 131072, 140000, t.len() / 2, t.len() - 1, t.len(), t.len() + 9] {
        probe(t, i, 42);
    }
    for &u in &[0usize, 1, 65535, 65536, 70000, 100000, 140000] {
        println!("big_from {} {} {}", u, t.from_utf16_with(u, 42), t.from_usv_with(u, 42));
    }

    // Drawn lines over random line boxes.
    let values = ["hello wrld\nnext", "a b c d e f\ng h\n\ni", "\u{e9}\u{e9} \u{65e5}\u{672c}\nx", "one\ntwo\nthree\nfour\nfive", ""];
    for case in 0..200u64 {
        let value = values[(g.n() % values.len() as u64) as usize];
        let text = Text(value);
        let n = value.len();
        let mut kids = Vec::new();
        let mut nodes = Vec::new();
        let count = g.n() % 6;
        let mut cursor = 0usize;
        for i in 0..count {
            let (a, b) = if g.n() % 5 == 0 {
                (g.n() as usize % (n + 3), g.n() as usize % (n + 3))
            } else {
                let a = cursor.min(n);
                let b = (a + (g.n() as usize % 8)).min(n);
                cursor = b;
                (a, b)
            };
            let id = 10 + i;
            let mut line = Node::new(Role::GenericContainer);
            line.set_class_name("\x1frune-line");
            if g.n() % 7 == 0 {
                line.set_author_id("bad");
            } else {
                line.set_author_id(format!("{}:{}", a, b));
            }
            if g.n() % 3 == 0 {
                line.set_is_spelling_error();
            }
            if g.n() % 4 == 0 {
                line.set_next_on_line(NodeId(id + 1));
            }
            if g.n() % 4 == 0 && i > 0 {
                line.set_previous_on_line(NodeId(id - 1));
            }
            kids.push(NodeId(id));
            nodes.push((NodeId(id), line));
        }
        let key = format!("{:x}:{}", g.n() % 50, g.n() % 2);
        let mut bx = Node::new(Role::GenericContainer);
        bx.set_class_name("\x1frune-lines");
        bx.set_author_id(key);
        bx.set_children(kids);
        nodes.push((NodeId(2), bx));
        let mut field = Node::new(Role::MultilineTextInput);
        field.set_value(value);
        let caret = g.n() as usize % (n + 2);
        field.set_text_selection(long_text_selection(NodeId(1), caret, caret));
        field.set_children(vec![NodeId(2)]);
        nodes.push((NodeId(1), field));
        let mut win = Node::new(Role::Window);
        win.set_children(vec![NodeId(1)]);
        nodes.push((NodeId(0), win));
        let tree = A11yTree::new(
            TreeUpdate {
                nodes,
                tree: Some(TreeInfo::new(NodeId(0))),
                tree_id: TreeId::ROOT,
                focus: NodeId(1),
                kind: UpdateKind::Full,
            },
            true,
        );
        let fnode = tree.node_by_id(NodeId(1)).unwrap();
        let Some((lt, sel)) = long_text(&fnode) else {
            println!("dcase {} no long_text", case);
            continue;
        };
        let state = drawn_state(&fnode, lt);
        println!(
            "dcase {} key {} caret {} up {} lines {}",
            case, state.content_key, state.caret_byte, state.upstream_caret, state.lines.len()
        );
        for d in &state.lines {
            println!("  line {} {}", d.start, d.end);
        }
        println!("  spans {:?}", spelling_spans(&state.lines));
        for at in 0..=n + 1 {
            let (sa, sb, sp) = spelling_run_at(&state.lines, n, at);
            let mut line = format!(
                "  at {} sp{},{},{} vle{} lof{} lin{:?}",
                at, sa, sb, sp, is_visual_line_end(&state.lines, at),
                lt.line_of_in(at, &state), lt.line_in(at, &state)
            );
            for unit in UNITS {
                let (ra, rb) = lt.range_at_offset(at, unit, &state);
                line += &format!(
                    " | {} {} {} {} {:?}",
                    lt.is_start_in(at, unit, &state),
                    lt.start_of_in(at, unit, &state),
                    lt.next_in(at, unit, &state.lines),
                    lt.prev_in(at, unit, &state.lines),
                    (ra, rb)
                );
                let fw = lt.step_in(at, unit, 2, &state.lines);
                let bw = lt.step_in(at, unit, -2, &state.lines);
                line += &format!(" {:?} {:?}", fw, bw);
            }
            line += &format!(
                " pg {} {} {}",
                page_start_at(lt, &state, at, 2),
                page_next_at(lt, &state, at, 2),
                page_prev_at(lt, &state, at, 2)
            );
            println!("{}", line);
        }
        println!("  count {}", tree.node_count());
    }
}
