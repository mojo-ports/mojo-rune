// Golden printer for the text port (parts 84.6 and 84.8): text.rs, text/node.rs and text/range.rs.
// Mounts the upstream rune-a11y geometry, roles, model, filter, tree and text modules unchanged
// (sibling `mod` lines are rewritten to #[path] by run.sh). Builds random documents of text runs and
// prints document text, position lookups by USV and UTF-16 index, every position-navigation step,
// and line ranges. Built and run by run.sh in this directory.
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

use model::{Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind};
use roles::Role;
use text::TextPosition;
use tree::A11yTree;

struct G(u64);

impl G {
    fn n(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
}

fn raw(p: &TextPosition) -> String {
    let r = p.to_raw();
    format!("{}:{}", r.node.0, r.character_index)
}

fn main() {
    let pool = ["hello world", "a\nb", "\u{e9} \u{fc} x", "\u{65e5}\u{672c} \u{8a9e}", "\u{1f600} ok", "", "x", "one two  three", " lead", "end "];
    let mut g = G(20260102);
    for case in 0..300u64 {
        let runs = (g.n() % 4 + 1) as u64;
        let mut nodes = Vec::new();
        let mut kids = Vec::new();
        for r in 0..runs {
            let id = 10 + r;
            kids.push(NodeId(id));
            let value = pool[(g.n() % pool.len() as u64) as usize];
            let mut run = Node::new(Role::TextRun);
            run.set_value(value);
            let lens: Vec<u8> = value.chars().map(|c| c.len_utf8() as u8).collect();
            let mut starts: Vec<u8> = Vec::new();
            let mut prev_space = true;
            for (i, c) in value.chars().enumerate() {
                let sp = c == ' ' || c == '\n';
                if !sp && prev_space {
                    starts.push(i as u8);
                }
                prev_space = sp;
            }
            run.set_character_lengths(lens);
            run.set_word_starts(starts);
            if r + 1 < runs && g.n() % 2 == 0 && !value.ends_with('\n') {
                run.set_next_on_line(NodeId(id + 1));
            }
            nodes.push((NodeId(id), run));
        }
        let mut doc = Node::new(Role::Document);
        doc.set_children(kids);
        nodes.push((NodeId(0), doc));
        let tree = A11yTree::new(
            TreeUpdate {
                nodes,
                tree: Some(TreeInfo::new(NodeId(0))),
                tree_id: TreeId::ROOT,
                focus: NodeId(0),
                kind: UpdateKind::Full,
            },
            true,
        );
        let root = tree.root();
        println!("case {} supports {}", case, root.supports_text_ranges());
        let all = root.document_range().text();
        println!("text {:?}", all);
        let usv = all.chars().count();
        let utf16 = all.encode_utf16().count();
        let ds = root.document_start();
        let de = root.document_end();
        println!("doc {} {} {} {}", raw(&ds), raw(&de), de.to_global_usv_index(), de.to_global_utf16_index());
        for i in 0..=usv + 1 {
            match root.text_position_from_global_usv_index(i) {
                None => println!("usv {} none", i),
                Some(p) => {
                    println!(
                        "usv {} {} u{} w{} l{} ws{} ls{} le{} ps{} pe{} sep{} fs{} ds{} de{}",
                        i, raw(&p), p.to_global_usv_index(), p.to_global_utf16_index(),
                        p.to_line_index(), p.is_word_start(), p.is_line_start(), p.is_line_end(),
                        p.is_paragraph_start(), p.is_paragraph_end(), p.is_paragraph_separator(),
                        p.is_format_start(), p.is_document_start(), p.is_document_end()
                    );
                    println!(
                        "nav {} {} {} {} {} {} {} {} {} {} {} {} {} {} {}",
                        raw(&p.forward_to_character_start()), raw(&p.forward_to_character_end()),
                        raw(&p.backward_to_character_start()), raw(&p.forward_to_word_start()),
                        raw(&p.forward_to_word_end()), raw(&p.backward_to_word_start()),
                        raw(&p.forward_to_line_start()), raw(&p.forward_to_line_end()),
                        raw(&p.backward_to_line_start()), raw(&p.forward_to_paragraph_start()),
                        raw(&p.forward_to_paragraph_end()), raw(&p.backward_to_paragraph_start()),
                        raw(&p.forward_to_format_start()), raw(&p.forward_to_format_end()),
                        raw(&p.backward_to_format_start())
                    );
                    println!("bias {} {}", raw(&p.biased_to_start()), raw(&p.biased_to_end()));
                    let r = p.to_degenerate_range();
                    println!("deg {} {:?}", r.is_degenerate(), r.text());
                }
            }
        }
        for i in 0..=utf16 + 1 {
            match root.text_position_from_global_utf16_index(i) {
                None => println!("u16 {} none", i),
                Some(p) => println!("u16 {} {}", i, raw(&p)),
            }
        }
        for li in 0..6 {
            match root.line_range_from_index(li) {
                None => println!("line {} none", li),
                Some(r) => println!("line {} {} {} {:?}", li, raw(&r.start()), raw(&r.end()), r.text()),
            }
        }
        println!("count {}", tree.node_count());
    }
}
