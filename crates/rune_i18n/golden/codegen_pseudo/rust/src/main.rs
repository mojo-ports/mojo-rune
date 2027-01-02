// Golden driver for codegen/pseudo.mojo. Prints the same lines as ../driver.mojo.
// Run: cargo run --quiet > rust.txt; pixi run mojo run ... driver.mojo > mojo.txt; diff rust.txt mojo.txt
// Upstream files are included by path (read only). `format` is a stub: pseudo only uses icu's brace matching.
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-i18n/src/decimal.rs"]
mod decimal;
#[path = "../../../../../../upstream/src/crates/rune-i18n/src/icu.rs"]
mod icu;
#[path = "../../../../../../upstream/src/crates/rune-i18n/src/codegen/pseudo.rs"]
mod pseudo;

use decimal::Decimal;

mod format {
    use crate::Decimal;
    #[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
    pub enum PluralCategory { Zero, One, Two, Few, Many, Other }
    pub struct Formats;
    impl Formats {
        pub fn ordinal(&self, _n: u64) -> PluralCategory { unimplemented!() }
        pub fn plural_decimal(&self, _d: &Decimal) -> PluralCategory { unimplemented!() }
        pub fn format_decimal(&self, _d: &Decimal) -> String { unimplemented!() }
    }
}

const CASES: &[&str] = &[
    "",
    "Hello",
    "Hello world, this is a test.",
    "Hi {{name}}!",
    "Hi {name}!",
    "{{ }}",
    "{{a,b}}",
    "{{a{b}}",
    "{{unterminated",
    "it's fine",
    "''",
    "'{literal}' and '}' tail",
    "'{unterminated",
    "'#' outside",
    "{n, plural, one {# item} other {# items}}",
    "You have {n, plural, offset:1 =0 {no items} one {# item} other {# items}} today",
    "{n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}",
    "{g, select, male {He} female {She} other {They}} went",
    "{n, plural, one {{g, select, male {He has '#' one} other {# one}}} other {# many}}",
    "{n, number} apples",
    "{d, date, short}",
    "{n, plural, one {x} other",
    "{n, plural, one}",
    "{unclosed",
    "stray } brace",
    "Zażółć gęślą jaźń {{naïve}} café",
    "日本語 text 混合",
    "{n, plural, one {'{' # '}'} other {# ''quoted''}}",
    "a, b, c",
    "{a,b}",
    "{a, foo, bar}",
];

const PLURALS: &[&str] = &["items", "files"];

fn esc(s: &str) -> String {
    s.chars().map(|c| if c.is_ascii() && !c.is_control() { c.to_string() } else { format!("\\u{{{:x}}}", c as u32) }).collect()
}

fn main() {
    use std::collections::BTreeMap;
    for (i, c) in CASES.iter().enumerate() {
        println!("case {i} src={}", esc(c));
        println!("  en_xa={}", esc(&pseudo::transform_en_xa(c)));
        println!("  ar_xb={}", esc(&pseudo::transform_ar_xb(c)));
    }
    println!("debug_build {} {} {} {}",
        pseudo::is_debug_build(Some("debug"), false), pseudo::is_debug_build(Some("release"), false),
        pseudo::is_debug_build(None, true), pseudo::is_debug_build(None, false));
    let mut src: BTreeMap<String, String> = BTreeMap::new();
    src.insert("greet".into(), "Hello {{name}}".into());
    src.insert("items.other".into(), "{n} items".into());
    src.insert("files.other".into(), "# files".into());
    src.insert("files.one".into(), "# file".into());
    for (k, v) in pseudo::derive_en_xa(&src) { println!("en {k} {}", esc(&v)); }
    for (k, v) in pseudo::derive_ar_xb(&src, PLURALS) { println!("ar {k} {}", esc(&v)); }
}
