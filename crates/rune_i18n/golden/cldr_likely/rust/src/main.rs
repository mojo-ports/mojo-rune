// Golden driver for cldr/{likely,plurals,numbers,lists,fallback,mod}.mojo. Prints the same lines as driver.mojo.
// run.sh copies upstream cldr.rs and cldr/*.rs into src/ (only the `rune_core::` paths are rewritten); the stubs
// below stand in for the crate items those files import.
#![allow(dead_code, unused)]

mod rune_core {
    pub struct DecimalSymbols;
    impl DecimalSymbols {
        pub fn new(_: char, _: Option<char>) -> Self {
            Self
        }
    }
    pub mod sort {
        pub fn small_sort_unstable_by<T, F: FnMut(&T, &T) -> bool>(v: &mut Vec<T>, mut less: F) {
            v.sort_by(|a, b| {
                if less(a, b) {
                    std::cmp::Ordering::Less
                } else if less(b, a) {
                    std::cmp::Ordering::Greater
                } else {
                    std::cmp::Ordering::Equal
                }
            });
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PluralCategory {
    Zero,
    One,
    Two,
    Few,
    Many,
    Other,
}

pub struct Decimal(String);

impl Decimal {
    pub fn new(s: &str) -> Self {
        Self(s.to_string())
    }
    pub fn split_sign(&self) -> (Option<char>, &str) {
        match self.0.as_bytes().first() {
            Some(b'-') => (Some('-'), &self.0[1..]),
            Some(b'+') => (Some('+'), &self.0[1..]),
            _ => (None, &self.0),
        }
    }
}

mod cldr;

use cldr::{LocaleId, Resolved, parse_maximized_tag};

const TAGS: &[&str] = &[
    "en", "en-US", "en-GB", "en-DE", "es", "es-MX", "es-AR", "pt", "pt-PT", "pt-BR", "pt-AO", "fr", "fr-CA",
    "de", "de-CH", "ja", "zh", "zh-TW", "zh-HK", "zh-Hant-MO", "zh-Hans-TW", "ko", "ru", "uk", "ar", "ar-EG",
    "ar-SA", "ar-EG-u-nu-latn", "he", "hi", "hi-Latn", "bn", "fa", "fa-u-nu-latn", "fa-u-nu-arabext", "th",
    "en-u-nu-thai", "zh-u-nu-hanidec", "sr", "sr-ME", "sr-Latn", "sr-Cyrl-ME", "bs-Cyrl", "nb", "nn", "no", "cy",
    "ga", "lv", "mt", "ro", "sl", "br", "cs", "pl", "be", "hr", "is", "it", "ca", "fi", "sv", "tr", "az-Arab",
    "uz-Arab", "pa-PK", "pa-IN", "mi", "mn", "ti", "kok-Latn", "und", "xx", "en-u-nu-arab", "en-u-nu-arabext",
    "de-u-nu-arab", "de-u-nu-latn", "ne", "mr", "my", "ckb", "ur-IN", "yue", "yue-CN", "es-419", "ccp", "atj",
    "hak-TW", "und-TW", "und-Hant", "und-Latn-US", "en-Zzzz-ZZ", "ca-ES-valencia", "en-x-private", "en_US",
    "e", "en-u-12", "ar-EG-u-nu-latn-foobar", "he-IL", "ht", "hi-Latn-IN", "lt", "ru-UA", "kk-Cyrl", "ko-KR",
];

const INTS: &[u64] = &[
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 19, 20, 21, 22, 23, 24, 25, 30, 40, 50, 60, 70, 71, 72, 80,
    90, 91, 99, 100, 101, 102, 111, 112, 200, 1000, 1000000, 2000000, 1234567,
];

const DECS: &[&str] = &[
    "0", "1", "1.0", "1.5", "0.0", "0.1", "0.01", "0.11", "2.00", "21.0", "0.21", "11.1", "1000000", "1000000.0",
    "12345678901234567890123456789012345678", "0.000000000000000000000000000000000000021",
    "1234567890123456789012345678901234567821",
];

const FORMATS: &[&str] = &[
    "0", "5", "1234", "12345", "123456", "1234567", "-1234567.5", "+12.500", "0.0012", "123456789012", "-5",
    "1029", "1234.5678", "-0", "100000", "10000000",
];

const LISTS: &[&[&str]] = &[
    &[],
    &["a"],
    &["a", "b"],
    &["a", "b", "c"],
    &["a", "b", "c", "d"],
    &["a", "isla"],
    &["a", "Isla"],
    &["a", "hielo"],
    &["a", "hi"],
    &["a", "oso"],
    &["a", "hora"],
    &["a", "8"],
    &["a", "11"],
    &["a", "11,5"],
    &["a", "11.000"],
    &["a", "110"],
    &["a", "11.5"],
    &["א", "שלום"],
    &["א", "hello"],
    &["א", "123"],
    &["a", "b", "iglesia"],
];

fn esc(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        if (' '..='~').contains(&c) && c != '\\' {
            out.push(c);
        } else {
            out.push_str(&format!("\\u{{{:x}}}", c as u32));
        }
    }
    out
}

fn cat(c: crate::PluralCategory) -> u8 {
    c as u8
}

fn main() {
    for tag in TAGS {
        println!("T {}", esc(tag));
        let id = LocaleId::parse_or_und(tag);
        println!("  id {id:?} numsys {}", id.numsys().unwrap_or("-"));
        let mut chain = Vec::new();
        id.for_each_fallback(|t| chain.push(t.to_owned()));
        println!("  chain {}", chain.join("|"));
        let mut pchain = Vec::new();
        id.for_each_plural_fallback(|t| pchain.push(t.to_owned()));
        println!("  pchain {}", pchain.join("|"));
        match parse_maximized_tag(tag) {
            None => println!("  max none"),
            Some(p) => println!(
                "  max {}-{}-{} raw {}-{} variants {}",
                p.max_language.as_str(),
                p.max_script.as_ref().map_or("", |s| s.as_str()),
                p.max_region.as_ref().map_or("", |r| r.as_str()),
                p.raw_language.as_str(),
                p.raw_region.as_ref().map_or("", |r| r.as_str()),
                p.variants.join(",")
            ),
        }
        let r = Resolved::for_locale(&id);
        let mut line = String::new();
        for &n in INTS {
            line.push_str(&cat(r.plural(n)).to_string());
        }
        println!("  card {line}");
        let mut line = String::new();
        for &n in INTS {
            line.push_str(&cat(r.ordinal(n)).to_string());
        }
        println!("  ord {line}");
        let mut line = String::new();
        for d in DECS {
            line.push_str(&cat(r.plural_decimal(&Decimal::new(d))).to_string());
        }
        println!("  cardd {line}");
        for f in FORMATS {
            println!("  fmt {f} {}", esc(&r.format_decimal(&Decimal::new(f))));
        }
        for items in LISTS {
            println!(
                "  list {} and {} or {}",
                esc(&items.join("|")),
                esc(&r.list_and(items.iter().copied())),
                esc(&r.list_or(items.iter().copied()))
            );
        }
    }
}
