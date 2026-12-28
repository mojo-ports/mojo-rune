// Golden driver for icu/decimal_offset.mojo. Prints the same lines as driver.mojo.
// Run: cargo run --quiet > rust.txt; pixi run mojo run ... driver.mojo > mojo.txt; diff rust.txt mojo.txt
// The upstream files are included by path (read only); decimal_offset sees the root `Decimal` as `crate::Decimal`.
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-i18n/src/decimal.rs"]
mod decimal;
#[path = "../../../../../../upstream/src/crates/rune-i18n/src/icu/decimal_offset.rs"]
mod decimal_offset;

use decimal::Decimal;
use decimal_offset::subtract_decimal_offset;

const CASES: &[(&str, u64)] = &[
    ("2.1234567890123456789012345678901234567890", 1),
    ("5", 0), ("5", 1), ("5", 5), ("5", 6),
    ("0", 1), ("0.0", 1), ("0.5", 1), ("-0.5", 1), ("-0", 1), ("-0.0", 1), ("-1", 1), ("-1.25", 3), ("-1.25", 0),
    ("1.0", 1), ("1.50", 1), ("1.05", 1), ("0.05", 1), ("0.95", 1), ("0.00", 1), ("-0.00", 2),
    ("007.25", 3), ("007.25", 8), ("00.00", 1), ("+3.5", 1), ("+0.5", 1), ("-3", 10), ("-3.001", 10),
    ("-3.100", 10), ("-9", 9), ("-9.9", 9), ("-10.5", 9),
    ("", 1), ("-", 1), ("+", 1), ("1e3", 1), ("1E3", 1), ("abc", 1), ("1.2.3", 1), (" 2.5 ", 1), ("2.5 ", 1),
    ("1_0", 1), (".5", 1), ("5.", 1), (".", 1), ("-.5", 1), ("1.5e2", 0),
    ("99999999999999999999999999999999.5", 1),
    ("123456789012345678901234567890", 12345678901234567891),
    ("0", 18446744073709551615), ("-1", 18446744073709551615),
    ("-18446744073709551615.5", 1), ("12345678901234567890.5", 12345678901234567891),
    ("1.5", 0), ("-0.1", 0),
];

fn main() {
    for (text, offset) in CASES {
        let r = subtract_decimal_offset(text, *offset);
        println!("subtract \"{}\" {} => {:?}", text, offset, r);
    }
}
