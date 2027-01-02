// Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/lib.rs (l.103 Action, l.405-425 builders).
// Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
// Golden printer for the panel-off builders: the same lines as golden.mojo. The bodies below are copied from
// lib.rs l.405-425 (the `not(feature = "panel")` variants), with `rune::` paths mapped to rune-el.
use rune_el::el::{el, Direction, El, Tx};

pub struct Action<S> {
    pub cap: &'static str,
    pub label: &'static str,
    pub run: fn(&mut S, &mut Tx),
}

pub struct Knobs;
pub struct Group;
#[derive(Clone, Copy)]
pub struct Style;

pub fn layer<S: 'static>(_: &Knobs, _: &'static [Group], _: Style, _: fn(&mut S) -> &mut Knobs) -> El {
    el().key("knobs-layer").unmirrored().dir(Direction::Ltr)
}

pub fn inline<S: 'static>(_: &Knobs, _: &'static [Group], _: Style, _: fn(&mut S) -> &mut Knobs, _: bool) -> El {
    el().key("knobs-panel")
}

pub fn side<S: 'static>(page: El, _: &Knobs, _: &'static [Group], _: Style, _: fn(&mut S) -> &mut Knobs) -> El {
    page
}

pub fn actions<S: 'static>(_: Style, _: &[Action<S>]) -> El {
    el().key("knobs-actions")
}

fn pick(_: &mut Counter) -> &mut Knobs {
    unimplemented!("the panel-off builders never call the accessor")
}

struct Counter {
    n: i32,
}

fn bump_a(s: &mut Counter, _: &mut Tx) {
    s.n += 1;
}

fn bump_b(s: &mut Counter, _: &mut Tx) {
    s.n += 10;
}

fn line(name: &str, e: &El) {
    let key = e.key.as_deref().unwrap_or("-");
    let dir = match e.flags.dir() {
        Some(Direction::Ltr) => "Ltr",
        Some(Direction::Rtl) => "Rtl",
        Some(Direction::Auto) => "Auto",
        None => "-",
    };
    let unmirrored = e.cold.rare_get().map_or(false, |r| r.unmirrored);
    println!("{} key={} dir={} unmirrored={} children={}", name, key, dir, unmirrored as u8, e.children.len());
}

fn main() {
    let k = Knobs;
    line("layer", &layer::<Counter>(&k, &[], Style, pick));
    line("inline", &inline::<Counter>(&k, &[], Style, pick, true));
    line("side", &side::<Counter>(el().key("page"), &k, &[], Style, pick));
    let acts: Vec<Action<Counter>> = vec![
        Action { cap: "A", label: "Bump one", run: bump_a },
        Action { cap: "B", label: "Bump ten", run: bump_b },
    ];
    line("actions", &actions::<Counter>(Style, &acts));
    let mut s = Counter { n: 0 };
    let mut tx = Tx::default();
    for a in &acts {
        println!("action cap={} label={}", a.cap, a.label);
        (a.run)(&mut s, &mut tx);
    }
    println!("ran n={}", s.n);
}
