// Golden driver for cldr/types.mojo. Prints the same lines as driver.mojo.
// run.sh generates src/cldr_src.rs from upstream cldr.rs (the module lines, the Resolved table and the
// tests are cut, and parse_bcp47 is made pub(crate)); the stubs below stand in for the crate items that
// the cut code no longer needs. Nothing in upstream is edited.
#![allow(dead_code, unused)]

mod rune_core {
    pub struct DecimalSymbols;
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

pub struct Decimal;
pub enum PluralCategory {}

mod cldr {
    use crate::rune_core;
    include!("cldr_src.rs");

    mod likely {
        use super::{Lang, Region, Script};
        pub(super) fn get_lr(_: &Lang, _: Region) -> Option<Script> {
            None
        }
        pub(super) fn get_l(_: &Lang) -> Option<(Script, Region)> {
            None
        }
        pub(super) fn maximize(l: Lang, s: Option<Script>, r: Option<Region>) -> (Lang, Option<Script>, Option<Region>) {
            (l, s, r)
        }
    }
}

use cldr::LocaleId;

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) & 0x7fff_ffff;
        self.0
    }
    fn pick(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

fn gen_tag(r: &mut Rng) -> String {
    let langs = ["en", "zh", "sr", "pt", "und", "fr", "ja", "ar", "hi", "es", "nb", "kok", "no", "ht", "", "abcdefghi"];
    let scripts = ["Latn", "hans", "HANT", "Cyrl", "Hani", "Arab", "Zzzz"];
    let regions = ["US", "gb", "419", "001", "MO", "HK", "PT", "IN", "ZZ", "150", "Xx"];
    let variants = ["1901", "posix", "abcde", "1996", "valencia", "0001"];
    let exts = [
        "u-nu-arab", "u-ca-gregory", "u-nu-latn-ca-buddhist", "u-nu", "u-co-phonebk-nu-thai",
        "u-attr-nu-deva", "x-private-xyz", "x", "x-a", "t-en-h0-hybrid", "a-foo-bar", "u-n1",
    ];
    let alph = b"abcxyz0189";
    let mut parts: Vec<String> = vec![langs[r.pick(langs.len())].to_string()];
    let n = r.pick(6);
    for _ in 0..n {
        match r.pick(9) {
            0 => parts.push(scripts[r.pick(scripts.len())].to_string()),
            1 => parts.push(regions[r.pick(regions.len())].to_string()),
            2 => parts.push(variants[r.pick(variants.len())].to_string()),
            3 | 4 => parts.push(exts[r.pick(exts.len())].to_string()),
            5 => parts.push("a-abc-a-def".to_string()),
            6 => {
                let m = 1 + r.pick(8);
                let mut s = String::new();
                for _ in 0..m {
                    s.push(alph[r.pick(alph.len())] as char);
                }
                parts.push(s);
            }
            _ => parts.push("1".to_string()),
        }
    }
    parts.join("-")
}

fn main() {
    let mut r = Rng(12345);
    for _ in 0..2000 {
        let tag = gen_tag(&mut r);
        let und = format!("{:?}", LocaleId::parse_or_und(&tag));
        let shown = match cldr::parse_bcp47(&tag) {
            Some((id, v)) => {
                let vs: Vec<String> = v.iter().map(|s| s.to_string()).collect();
                format!("{:?} [{}]", id, vs.join(","))
            }
            None => "NONE".to_string(),
        };
        println!("{} => {} | {}", tag, und, shown);
    }
    let keys = b"abcdef";
    let offs: [u16; 4] = [0, 2, 4, 6];
    let vals: [u8; 3] = [1, 2, 3];
    for needle in ["ab", "cd", "ef", "zz", "a", "abc", "ac"] {
        match cldr::lookup_packed(keys, &offs, &vals, needle.as_bytes()) {
            Some(v) => println!("lookup {} {}", needle, v),
            None => println!("lookup {} NONE", needle),
        }
    }
}
