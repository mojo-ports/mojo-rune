#![allow(dead_code, unused)]
mod model {
    use std::ops::Range;

    #[derive(Clone, Debug, Default, PartialEq, Eq)]
    pub(crate) struct Code {
        pub ranges: Vec<Range<usize>>,
        pub whole: bool,
    }

    pub(crate) fn mono_size(_font: ()) -> f32 {
        0.0
    }
}

#[path = "../../../../upstream/src/crates/rune-mermaid/src/canvas/code.rs"]
mod code;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).unwrap();
    for line in text.lines() {
        let (t, c) = code::split(line);
        let ranges: Vec<String> = c.ranges.iter().map(|r| format!("{}-{}", r.start, r.end)).collect();
        println!("{}\t{}\t{}", t, c.whole, ranges.join(","));
    }
}
