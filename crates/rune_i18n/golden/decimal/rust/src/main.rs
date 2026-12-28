// Golden driver for decimal.mojo. Prints the same lines as driver.mojo.
// Run: cargo run --quiet > rust.txt; pixi run mojo run ... driver.mojo > mojo.txt; diff rust.txt mojo.txt
// The upstream file is included by path (read only); its private items are visible here as a child module.
#![allow(dead_code)]

#[path = "../../../../../../upstream/src/crates/rune-i18n/src/decimal.rs"]
mod decimal;

use decimal::{Decimal, FloatPrecision, Sign};

const PARSE: &[&str] = &[
    "", "-", "+", "0", "-0", "+0", "001.20", "1.0", "-1234.50", ".5", "5.", "-9000E-10", "100e-2",
    "1e3", "1E+3", "1e-0", "-0e-5", "1.2.3", "1e", "1e+", "abc", "1_0", "12e1000", "12e1001",
    "1e-1001", "1.5e-1000", "007", "000", "-.5", ".", "+.5e1", "123.456e-2", "9.99e2", "0.0050",
    "1234.5e-3", " 1", "1 ", "1.5e+2", "00.00e5", "5e0000", "e5", "-e5", "1e5e5", "1.e5",
    "99999999999e-5", "0.000e3", "-0.0e-4", "12345e-2", "1e-1000", "1e-999", "10e-1000",
];

const ROUND_IN: &[&str] = &[
    "1234.5678", "-1234.5678", "0.5", "-0.5", "0.4999", "-0.0001", "9.995", "99.5", "-99.5", "0",
    "0.000", "-7", "123", "0.05", "-0.05", "999.999", "1.5", "2.5", "-2.5", "0.0050", "007.25",
    "-0.9", "9",
];

const POSITIONS: &[i16] = &[-3, -2, -1, 0, 1, 2, 3, 5];

const MUL_IN: &[&str] = &["1.5", "-0.25", "0", "00.10", "123", "-0.0"];
const MUL_DELTA: &[i16] = &[-5, -2, -1, 0, 1, 2, 5, 12, -32768, 32767];
const CHK_DELTA: &[i32] = &[-5, -1, 0, 3, -131072, -131073, 131072, 131073, 2147483647, -2147483648];

const TRIM_IN: &[&str] = &["1.500", "-0.000", "7", "+0.10", "0.0", "-12.3400", "000.000", "-0.5"];

const FLOATS: &[(&str, f64)] = &[
    ("0.0", 0.0),
    ("-0.0", -0.0),
    ("1.0", 1.0),
    ("-1.5", -1.5),
    ("0.1", 0.1),
    ("0.30000000000000004", 0.30000000000000004),
    ("1e16", 1e16),
    ("1e21", 1e21),
    ("1.5e-7", 1.5e-7),
    ("5e-324", 5e-324),
    ("123456.789", 123456.789),
    ("1e300", 1e300),
    ("-2.5e-10", -2.5e-10),
    ("3.0", 3.0),
    ("9007199254740993", 9007199254740993.0),
    ("NaN", f64::NAN),
    ("inf", f64::INFINITY),
    ("-inf", f64::NEG_INFINITY),
    ("2.675", 2.675),
    ("1/3", 1.0 / 3.0),
    ("-1e-5", -1e-5),
    ("max", f64::MAX),
    ("65536.5", 65536.5),
    ("0.001", 0.001),
];

fn summarize(s: &str) -> String {
    if s.len() <= 200 {
        s.to_string()
    } else {
        format!("LONG {} {} {}", s.len(), &s[..60], &s[s.len() - 60..])
    }
}

fn sign_name(s: Sign) -> &'static str {
    match s {
        Sign::None => "None",
        Sign::Negative => "Negative",
        Sign::Positive => "Positive",
    }
}

fn main() {
    let _ = FloatPrecision::RoundTrip;
    for s in PARSE {
        match Decimal::try_from_str(s) {
            Ok(d) => println!("parse \"{}\" => {}", s, summarize(&format!("{:?}", d))),
            Err(_) => println!("parse \"{}\" => ERR", s),
        }
    }
    for b in [&b"1.25"[..], &b"-"[..], &b"0x"[..]] {
        match Decimal::try_from_utf8(b) {
            Ok(d) => println!("utf8 {:?} => {:?}", std::str::from_utf8(b).unwrap(), d),
            Err(_) => println!("utf8 {:?} => ERR", std::str::from_utf8(b).unwrap()),
        }
    }
    let floats: &[(&str, f64)] = FLOATS;
    for (label, v) in floats {
        match Decimal::try_from_f64(*v, FloatPrecision::RoundTrip) {
            Ok(d) => println!("f64 {} => {:?}", label, d),
            Err(_) => println!("f64 {} => ERR", label),
        }
    }
    for s in ROUND_IN {
        for &p in POSITIONS {
            let base = Decimal::try_from_str(s).unwrap();
            let mut d = base.clone();
            d.round(p);
            println!("round {} {} => {:?}", s, p, d);
            let mut d = base.clone();
            d.round_half_expand(p);
            println!("round_half_expand {} {} => {:?}", s, p, d);
            let mut d = base.clone();
            d.trunc(p);
            println!("trunc {} {} => {:?}", s, p, d);
            let mut d = base.clone();
            d.ceil(p);
            println!("ceil {} {} => {:?}", s, p, d);
            let mut d = base.clone();
            d.floor(p);
            println!("floor {} {} => {:?}", s, p, d);
        }
    }
    for s in MUL_IN {
        for &dl in MUL_DELTA {
            let mut d = Decimal::try_from_str(s).unwrap();
            d.multiply_pow10(dl);
            println!("mul {} {} => {}", s, dl, summarize(&format!("{:?}", d)));
        }
        for &dl in CHK_DELTA {
            let mut d = Decimal::try_from_str(s).unwrap();
            let ok = d.checked_multiply_pow10(dl);
            println!("chk {} {} => {} {}", s, dl, ok, summarize(&format!("{:?}", d)));
        }
    }
    for s in TRIM_IN {
        let base = Decimal::try_from_str(s).unwrap();
        let mut t = base.clone();
        t.trim_end();
        let mut neg = base.clone();
        neg.set_sign(Sign::Negative);
        let mut pos = base.clone();
        pos.set_sign(Sign::Positive);
        let mut none = base.clone();
        none.set_sign(Sign::None);
        println!(
            "ops {} sign={} trim={:?} abs={:?} neg={:?} pos={:?} none={:?} zero={} mstart={} mend={}",
            s,
            sign_name(base.sign()),
            t,
            base.absolute(),
            neg,
            pos,
            none,
            base.is_zero(),
            base.nonzero_magnitude_start(),
            base.nonzero_magnitude_end()
        );
    }
    let ints: &[i64] = &[0, -1, 42, i64::MIN, i64::MAX];
    for &v in ints {
        println!("int {} => {:?}", v, Decimal::from(v));
    }
    for &v in &[0u64, u64::MAX] {
        println!("uint {} => {:?}", v, Decimal::from(v));
    }
    println!("default => {:?}", Decimal::default());
}
