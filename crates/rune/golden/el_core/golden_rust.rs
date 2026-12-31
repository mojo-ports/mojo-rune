// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el.rs, crates/rune-el/src/el/layout.rs
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer for the el core subset: the same lines as golden.mojo, calling rune-el directly.
use rune_core::color::Color;
use rune_el::el::{col, el, row, spacer, text, Direction, Drag, DragAutoScroll, El, Phase, PointerKind, SwipeEdge};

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

fn drag(phase: Phase, x: f32, dx: f32, clicks: u32, cancelled: bool, edge: Option<SwipeEdge>) -> Drag {
    Drag {
        phase,
        x,
        y: 2.5,
        w: 100.0,
        h: 40.0,
        start_x: x - dx,
        start_y: 2.5,
        dx,
        dy: 0.0,
        data: 0.0,
        data_xy: [0.0, 0.0],
        data_rect: [0.0, 0.0, 0.0, 0.0],
        clicks,
        cancelled,
        escaped: false,
        rtl: false,
        touch: edge.is_some(),
        window: [x, 2.5],
        screen: None,
        edge,
        press_mods: Default::default(),
        velocity: [0.0, 0.0],
        time: 0.0,
        frame_id: 0,
        telemetry: Default::default(),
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
    let drags = [
        drag(Phase::Down, 10.0, 0.0, 1, false, None),
        drag(Phase::Move, 24.5, 14.5, 1, false, None),
        drag(Phase::Up, 30.0, 20.0, 2, true, Some(SwipeEdge::Left)),
    ];
    for (i, d) in drags.iter().enumerate() {
        println!(
            "drag {} phase={:?} x={} start_x={} dx={} clicks={} cancelled={} touch={} edge={:?} kind={:?} down={}",
            i + 1,
            d.phase,
            bits(d.x),
            bits(d.start_x),
            bits(d.dx),
            d.clicks,
            d.cancelled(),
            d.touch(),
            d.edge(),
            d.telemetry.kind,
            d.phase == Phase::Down
        );
    }
    for (i, e) in SwipeEdge::ALL.iter().enumerate() {
        println!("edge {} {:?}", i, e);
    }
    for k in [PointerKind::Mouse, PointerKind::Touch, PointerKind::Pen] {
        println!("pointer_kind {:?} default={}", k, k == PointerKind::default());
    }
    let autos = [
        ("default", DragAutoScroll::default()),
        ("custom", DragAutoScroll::new(20.0, 300.0).min_speed(30.0)),
        ("disabled", DragAutoScroll::disabled()),
    ];
    for (name, a) in autos.iter() {
        let mut line = format!("auto {} enabled={}", name, a.is_enabled());
        for p in [-5.0f32, 0.0, 10.0, 50.0, 150.0, 290.0, 300.0, 320.0] {
            line.push_str(&format!(" {}", bits(a.speed(p, 0.0, 300.0))));
        }
        println!("{}", line);
    }
    for (name, s) in [("latin", "abc"), ("hebrew", "\u{5e9}\u{5dc}\u{5d5}\u{5dd}"), ("digits", "123")] {
        let d = Direction::of(s);
        println!("direction {} of={:?} rtl={}", name, d, d.map(|x| x.is_rtl()).unwrap_or(false));
    }
    println!("direction default={:?}", Direction::default());
}
