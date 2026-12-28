// Golden driver: prints the knobs icon table from upstream rune-knobs icons.rs in a stable text format.
// icons.rs is included as-is; a stub `rune::Icon` stands in for the facade crate. Build with --edition 2015
// (its `use rune::Icon` is crate-root relative there). Mirrors golden.mojo line for line.
mod rune {
    #[derive(Clone, Copy, Debug)]
    pub struct Icon {
        pub name: &'static str,
        pub view: f32,
        pub body: &'static str,
    }
}

#[path = "../../../../../upstream/src/crates/rune-knobs/src/icons.rs"]
mod icons;

fn main() {
    let all = [
        &icons::UNDO, &icons::RANDOM, &icons::RESET, &icons::COPY, &icons::TARGET,
        &icons::CARET_DOWN, &icons::CARET_LEFT, &icons::CARET_RIGHT, &icons::SEARCH, &icons::CHECK,
    ];
    for i in all.iter() {
        println!("{} {:?} {}", i.name, i.view, i.body);
    }
}
