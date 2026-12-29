// Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/el.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer: the same lines as golden.mojo. It includes the upstream el.rs unchanged.
#![allow(dead_code)]

#[path = "../../../../../upstream/src/crates/rune/src/flat_core/el.rs"]
mod flat_el;

use std::any::Any;

use flat_el::{ClipAxes, El, Tx, col, el, row, text};
use rune_core::Color;

#[derive(Default)]
struct State {
    count: i64,
    tx_calls: i64,
}

fn inc(s: &mut State) {
    s.count += 1;
}

fn bump(s: &mut State, _tx: &mut Tx) {
    s.count += 10;
    s.tx_calls += 1;
}

fn fb(x: f32) -> String {
    format!("{:08x}", x.to_bits())
}

fn cl(c: Color) -> String {
    format!("{},{},{},{}", fb(c.r), fb(c.g), fb(c.b), fb(c.a))
}

macro_rules! ln {
    ($x:expr) => {
        format!("{}:{}", $x.tag(), fb($x.value()))
    };
}

fn print_node(e: &El, depth: usize) {
    let key = e.key_ref().unwrap_or("-");
    let role = e.role_name();
    let text_s = match &e.text {
        Some(t) => t.content.clone(),
        None => "-".to_string(),
    };
    let pad = e.style.padding();
    let gap = e.style.gap();
    let ins = e.style.inset();
    let size = e.style.size();
    let mut line = format!("node d={} role={} key={}", depth, role, key);
    line += &format!(" kids={} text={}", e.children.len(), text_s);
    line += &format!(" fill={} hover={}", cl(e.fill), cl(e.hover));
    line += &format!(" border={}:{}", fb(e.border_width), cl(e.border));
    line += &format!(
        " radii={},{},{},{}",
        fb(e.radii[0]),
        fb(e.radii[1]),
        fb(e.radii[2]),
        fb(e.radii[3])
    );
    line += &format!(" shadows={}", e.shadows.len());
    line += &format!(" focusable={}", if e.focusable { "1" } else { "0" });
    line += &format!(" size={},{}", ln!(size.width), ln!(size.height));
    line += &format!(
        " pad={}|{}|{}|{}",
        ln!(pad.left),
        ln!(pad.right),
        ln!(pad.top),
        ln!(pad.bottom)
    );
    line += &format!(" gap={},{}", ln!(gap.width), ln!(gap.height));
    line += &format!(
        " inset={}|{}|{}|{}",
        ln!(ins.left),
        ln!(ins.right),
        ln!(ins.top),
        ln!(ins.bottom)
    );
    line += &format!(" press={}", if e.on_press.is_some() { "1" } else { "0" });
    println!("{}", line);
}

fn walk(e: &El, depth: usize, st: &mut State) {
    print_node(e, depth);
    if let Some(p) = &e.on_press {
        let mut tx = Tx;
        let any: &mut dyn Any = &mut *st;
        (**p)(any, &mut tx);
        println!(
            "press d={} count={} tx_calls={}",
            depth, st.count, st.tx_calls
        );
    }
    for c in &e.children {
        walk(c, depth + 1, st);
    }
}

fn tree1() -> El {
    col()
        .size(120.0, 80.0)
        .gap(4.0)
        .px(8.0)
        .py(2.0)
        .fill(Color::WHITE)
        .radius(3.0)
        .border(1.0, Color::TRANSPARENT)
        .child(text("hello").color(Color::BLACK))
        .child(row().w_full().h_full().center().child(el().absolute(10.0, 20.0).on_press(inc)))
}

fn tree2() -> El {
    row()
        .key("bar")
        .gap(2.0)
        .child(el().on_press(inc).child(text("a")))
        .child(el().role("link").on_press(bump).focusable(true))
}

fn tree3() -> El {
    col()
        .shadow(2.0, 4.0, Color::WHITE)
        .hover(Color::BLACK)
        .radius(2.0)
        .focusable(true)
        .label("x")
        .checked(true)
        .child(text("b").color(Color::WHITE))
        .child(el().on_press(bump).border(0.5, Color::WHITE).center_y().px(1.0))
}

fn tree4() -> El {
    col()
        .w_full()
        .child(text("c"))
        .child(el().role("tab").on_press(inc).size(10.0, 10.0).py(3.0).gap(1.0))
}

fn run_tree(i: usize, tree: El) {
    println!("tree {}", i);
    let mut st = State::default();
    walk(&tree, 0, &mut st);
    println!("final count={} tx_calls={}", st.count, st.tx_calls);
}

fn main() {
    run_tree(0, tree1());
    run_tree(1, tree2());
    run_tree(2, tree3());
    run_tree(3, tree4());
    let outer = [0.0f32, 0.0, 100.0, 50.0];
    let rect = [10.0f32, -5.0, 200.0, 30.0];
    for (name, c) in [("both", ClipAxes::Both), ("x", ClipAxes::X), ("y", ClipAxes::Y)] {
        let r = c.intersect(outer, rect);
        println!("clip {} {},{},{},{}", name, fb(r[0]), fb(r[1]), fb(r[2]), fb(r[3]));
    }
}
