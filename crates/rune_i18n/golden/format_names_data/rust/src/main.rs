// Golden driver for format/names_data.mojo. Prints the same lines as driver.mojo.
// Run: cargo run --quiet > rust.txt; pixi run mojo run ... driver.mojo > mojo.txt; diff rust.txt mojo.txt
#![allow(dead_code)]

mod rune_core {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub enum NameWidth {
        Wide,
        Abbreviated,
        Narrow,
        Short,
    }
}

#[path = "names_data.rs"]
mod names_data;

fn main() {
    names_data::golden_dump();
}
