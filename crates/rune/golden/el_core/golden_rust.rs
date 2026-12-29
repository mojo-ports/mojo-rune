// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer for the el core subset: the same lines as golden.mojo, calling rune-el directly.
use rune_core::color::Color;
use rune_el::el::{col, el, row, spacer, text, El};

fn bits(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn color(c: Color) -> String {
    format!("{},{},{},{}", bits(c.r), bits(c.g), bits(c.b), bits(c.a))
}

fn dump(e: &El, node_depth: usize) {
    let text = match &e.text {
        Some(t) => t.content.as_str().to_string(),
        None => "-".to_string(),
    };
    println!(
        "{} n={} text={} fill={} radius={} opacity={}",
        node_depth,
        e.children.len(),
        text,
        color(e.vis.fill),
        bits(e.vis.radius),
        bits(e.vis.opacity)
    );
    for child in &e.children {
        dump(child, node_depth + 1);
    }
}

fn main() {
    let c1 = Color { r: 0.25, g: 0.5, b: 0.75, a: 1.0 };
    let c2 = Color { r: 0.1, g: 0.2, b: 0.3, a: 0.5 };
    let trees: Vec<(&str, El)> = vec![
        ("text", text("hello")),
        (
            "row_gap",
            row()
                .gap(4.0)
                .child(text("ab"))
                .child(spacer())
                .child(el().size(10.0, 6.0).fill(c1).radius(3.0)),
        ),
        ("col_opacity", col().child(el().fill(c2).opacity(0.5).child(text("x")))),
        (
            "radius_key",
            el().radius(4.0).fill(c1).child(el().key("knob").size(18.0, 18.0).radius(9.0).fill(c2).opacity(0.25)),
        ),
        (
            "col_nested",
            col()
                .gap(8.0)
                .child(row().child(spacer()).child(text("a long label")))
                .child(el().size(2.0, 2.0).fill(c2)),
        ),
    ];
    for (i, (name, tree)) in trees.iter().enumerate() {
        println!("tree {} {}", i + 1, name);
        dump(tree, 0);
    }
}
