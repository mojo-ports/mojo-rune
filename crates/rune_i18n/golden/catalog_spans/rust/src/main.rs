#![allow(dead_code, unused_imports)]
// Golden driver: the upstream catalog/spans.rs and catalog/storage.rs compiled unchanged.
#[path = "../../../../../../upstream/src/crates/rune-i18n/src/catalog/spans.rs"]
mod spans;
#[path = "../../../../../../upstream/src/crates/rune-i18n/src/catalog/storage.rs"]
mod storage;
mod driver;

fn main() {
    driver::run();
}
