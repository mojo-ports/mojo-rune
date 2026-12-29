#![allow(dead_code, unused)]
// Golden driver: for each corpus case prints the outcome of graph/lenient.rs (Reader) over a
// test-only Words parser that mirrors lenient_tests.rs. Words accepts ASCII letters and digits
// only, as the Mojo port does (see driver.mojo). Build: rustc -O -o <bin> rust_driver_main.rs.
// Run: <bin> <corpus>.
#[path = "../../../../upstream/src/crates/rune-mermaid/src/error.rs"]
mod error;
#[path = "../../../../upstream/src/crates/rune-mermaid/src/graph/lenient.rs"]
mod lenient;

use error::ParseFail;
use lenient::{Lenient, Reader};

struct Words {
    items: Vec<String>,
    limit: usize,
}

impl Lenient for Words {
    type Mark = usize;
    fn mark(&self) -> usize {
        self.items.len()
    }
    fn undo(&mut self, mark: usize) {
        self.items.truncate(mark);
    }
    fn read_statement(&mut self, s: &str) -> Option<()> {
        self.items.push(s.to_owned());
        (s.bytes().all(|c| c.is_ascii_alphanumeric() || c == b'{' || c == b'}' || c == b' ')
            && !s.starts_with('!'))
        .then_some(())
    }
    fn limit(&self) -> Option<ParseFail> {
        (self.limit > 0 && self.items.len() > self.limit)
            .then_some(ParseFail::ItemLimit { limit: self.limit, kind: "items" })
    }
}

fn hx(s: &str) -> String {
    s.bytes().map(|b| format!("{:02x}", b)).collect()
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).unwrap();
    for line in text.lines() {
        let fields: Vec<&str> = line.split('\u{1f}').collect();
        let limit: usize = fields[0].parse().unwrap();
        let mut r = Reader::default();
        let mut p = Words { items: Vec::new(), limit };
        let mut status = "O".to_string();
        for (idx, s) in fields[1..].iter().enumerate() {
            if let Err(fail) = r.read(&mut p, idx + 1, s) {
                status = match fail {
                    ParseFail::ItemLimit { limit, kind } => format!("I{}:{}", limit, hx(kind)),
                    _ => unreachable!(),
                };
                break;
            }
        }
        let items: Vec<String> = p.items.iter().map(|s| hx(s)).collect();
        let no_items = match r.into_no_items() {
            ParseFail::NoItems { first_unrecognized: Some((l, s)) } => format!("N{}:{}", l, hx(&s)),
            ParseFail::NoItems { first_unrecognized: None } => "N-".to_string(),
            _ => unreachable!(),
        };
        println!("{}\t{}\t{}", status, items.join(","), no_items);
    }
}
