// Golden driver: prints the same lines as golden_scan.mojo for diffing.
#![allow(dead_code)]

#[path = "../../../../upstream/src/crates/rune-devtools/src/rewind/capture/decode/scan.rs"]
mod scan;

use scan::*;

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn show<T: std::fmt::Debug>(r: Result<T, String>) -> String {
    match r {
        Ok(v) => format!("ok {v:?}"),
        Err(e) => format!("err {e}"),
    }
}

fn ushow(r: Result<(), String>) -> String {
    match r {
        Ok(()) => "ok".to_string(),
        Err(e) => format!("err {e}"),
    }
}

fn showf64(r: Result<f64, String>) -> String {
    match r {
        Ok(v) => format!("ok {:016x}", v.to_bits()),
        Err(e) => format!("err {e}"),
    }
}

fn showf32(r: Result<f32, String>) -> String {
    match r {
        Ok(v) => format!("ok {:08x}", v.to_bits()),
        Err(e) => format!("err {e}"),
    }
}

const NUMS: &[&str] = &[
    "0", "-0", "7", "123", "-1", "01", "-01", "1.5", "1e3", "1E+2", "-2.5e-3", "1.", "1e", "1e+",
    "-", "x", "18446744073709551615", "18446744073709551616", "-9223372036854775808",
    "-9223372036854775809", "9223372036854775807", "4294967295", "4294967296", "-2147483648",
    "-2147483649", "1e400", "0.1",
];

const STRS: &[&[u8]] = &[
    b"\"abc\"",
    b"\"\"",
    b"\"a\\nb\\t\\\"\\\\\\/\\b\\f\\r\"",
    b"\"\\u00e9\\u20ac\"",
    b"\"\\ud83d\\ude00\"",
    b"\"\\ud83d\"",
    b"\"\\ude00\"",
    b"\"\\ud83dx\"",
    b"\"\\ud83d\\u0041\"",
    b"\"\\u12G4\"",
    b"\"\\u12\"",
    b"\"\\x\"",
    b"\"abc",
    b"\"a\x01\"",
    b"\"\\",
    b"  \"ws\"  ",
    b"nul",
    b"null",
    b"  null  ",
    b"123",
    b"true",
    b"tru",
    b"  false",
];

const SKIPS: &[&[u8]] = &[
    b"\"x\"",
    b"{\"a\":[1,2,{}]}",
    b"{}",
    b"[]",
    b"tru",
    b"true",
    b"nul",
    b"-",
    b"@",
    b"[1,]",
    b"{\"a\" 1}",
    b"-0.5e+2",
    b"[[[]]]",
];

fn parse_doc(s: &[u8]) -> Result<String, String> {
    let mut c = JsonCursor::new(s)?;
    let mut a: Option<u64> = None;
    let mut b: Option<String> = None;
    let mut t: Option<bool> = None;
    let mut items: Option<Vec<u64>> = None;
    let mut e: Option<u64> = None;
    c.parse_object("doc", |c, k| match k {
        "a" => {
            let v = c.parse_u64()?;
            set_once(&mut a, v, "a")
        }
        "b" => {
            let v = c.parse_string()?;
            set_once(&mut b, v, "b")
        }
        "t" => {
            let v = c.parse_bool()?;
            set_once(&mut t, v, "t")
        }
        "c" => {
            ensure_unset(&items, "c")?;
            let mut v = Vec::new();
            c.parse_array_bounded("c", 3, |c, _| {
                v.push(c.parse_u64()?);
                Ok(())
            })?;
            items = Some(v);
            Ok(())
        }
        "e" => {
            ensure_unset(&e, "e")?;
            e = Some(c.parse_u64()?);
            Ok(())
        }
        _ => c.skip_value(),
    })?;
    c.finish()?;
    let a = req(a, "a")?;
    let bs = b.map(|s| hex(s.as_bytes())).unwrap_or("-".to_string());
    let ts = t.map(|v| v.to_string()).unwrap_or("-".to_string());
    let cs = items
        .map(|v| format!("[{}]", v.iter().map(|x| x.to_string()).collect::<Vec<_>>().join(",")))
        .unwrap_or("-".to_string());
    let es = e.map(|v| v.to_string()).unwrap_or("-".to_string());
    Ok(format!("a={a} b={bs} t={ts} c={cs} e={es}"))
}

fn main() {
    println!("max_depth {MAX_JSON_DEPTH}");

    for (i, t) in NUMS.iter().enumerate() {
        let b = t.as_bytes();
        let mut c = JsonCursor::new(b).unwrap();
        let r = show(c.parse_u64());
        println!("n{i} u64 {r} | {}", ushow(c.finish()));
        let mut c = JsonCursor::new(b).unwrap();
        let r = show(c.parse_u32());
        println!("n{i} u32 {r} | {}", ushow(c.finish()));
        let mut c = JsonCursor::new(b).unwrap();
        let r = show(c.parse_i64());
        println!("n{i} i64 {r} | {}", ushow(c.finish()));
        let mut c = JsonCursor::new(b).unwrap();
        let r = show(c.parse_i32());
        println!("n{i} i32 {r} | {}", ushow(c.finish()));
        let mut c = JsonCursor::new(b).unwrap();
        let r = showf64(c.parse_f64());
        println!("n{i} f64 {r} | {}", ushow(c.finish()));
        let mut c = JsonCursor::new(b).unwrap();
        let r = showf32(c.parse_f32());
        println!("n{i} f32 {r} | {}", ushow(c.finish()));
    }

    for (i, s) in STRS.iter().enumerate() {
        let mut c = JsonCursor::new(s).unwrap();
        let r = match c.parse_string() {
            Ok(v) => format!("ok {}", hex(v.as_bytes())),
            Err(e) => format!("err {e}"),
        };
        let mut c = JsonCursor::new(s).unwrap();
        let r2 = match c.parse_opt_string() {
            Ok(None) => "ok none".to_string(),
            Ok(Some(v)) => format!("ok some {}", hex(v.as_bytes())),
            Err(e) => format!("err {e}"),
        };
        let mut c = JsonCursor::new(s).unwrap();
        let r3 = show(c.parse_null());
        let mut c = JsonCursor::new(s).unwrap();
        let r4 = show(c.parse_bool());
        println!("s{i} str {r} | opt {r2} | null {r3} | bool {r4}");
    }

    for (i, s) in SKIPS.iter().enumerate() {
        let mut c = JsonCursor::new(s).unwrap();
        let r = ushow(c.skip_value());
        println!("k{i} skip {r} | {}", ushow(c.finish()));
    }

    let long_key = "\\u0061".repeat(130);
    let deep_ok = format!("{{\"a\":1,\"z\":{}{}}}", "[".repeat(63), "]".repeat(63));
    let deep_bad = format!("{{\"a\":1,\"z\":{}{}}}", "[".repeat(64), "]".repeat(64));
    let docs: Vec<String> = vec![
        "{\"a\":1,\"b\":\"x\",\"t\":true,\"c\":[1,2,3]}".into(),
        "{\"a\":1,\"a\":2}".into(),
        "{\"b\":\"x\"}".into(),
        "{}".into(),
        "{\"a\":1,\"zz\":{\"q\":[1,{\"r\":null}],\"s\":\"\\u00e9\"},\"b\":\"y\"}".into(),
        "{\"a\":1,\"c\":[1,2,3,4]}".into(),
        "{\"a\":1,\"c\":[]}".into(),
        "{\"a\":1,\"c\":[1,2,]}".into(),
        "{\"a\":1 \"b\":\"x\"}".into(),
        "{\"a\" 1}".into(),
        "{\"a\":1,}".into(),
        "{\"a\":1,\"e\":1,\"e\":2}".into(),
        "{\"\\u0061\":5}".into(),
        "{\"a\":1,\"\\x\":2}".into(),
        "{\"a\":1".into(),
        "{\"a\":1}x".into(),
        "{\"b\":\"\\ud83d\\ude00\",\"a\":-0}".into(),
        "{\"a\":1,\"c\":[1],\"c\":[2]}".into(),
        format!("{{\"{long_key}\":1,\"a\":2}}"),
        deep_ok,
        deep_bad,
    ];
    for (i, d) in docs.iter().enumerate() {
        let r = match parse_doc(d.as_bytes()) {
            Ok(s) => format!("ok {s}"),
            Err(e) => format!("err {e}"),
        };
        println!("d{i} {r}");
    }
}
