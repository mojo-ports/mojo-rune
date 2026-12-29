// Golden printer: compiles the upstream json_fmt/prim.rs unchanged and prints the same text as golden.mojo.
// Build: rustc --edition 2024 -o <scratch>/golden_rust crates/rune_perf_monitor/golden/json_fmt_prim/golden_rust.rs
#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/json_fmt/prim.rs"]
#[allow(dead_code)]
mod prim;

use prim::ScratchWriter;
use std::io::{self, Write};

fn line(label: &str, f: impl FnOnce(&mut ScratchWriter<'_>) -> io::Result<()>) {
    let mut buf: Vec<u8> = Vec::new();
    {
        let mut w = ScratchWriter::new(&mut buf);
        f(&mut w).unwrap();
        w.finish().unwrap();
    }
    println!("{}={}", label, String::from_utf8(buf).unwrap());
}

fn str_line(label: &str, f: impl FnOnce(&mut Vec<u8>) -> io::Result<()>) {
    let mut buf: Vec<u8> = Vec::new();
    f(&mut buf).unwrap();
    println!("{}={}", label, String::from_utf8(buf).unwrap());
}

fn main() {
    let f64s = [1.0, 0.1, -2.5, 1e20, 1.5e-5, 0.0, -0.0, f64::NAN, f64::INFINITY, 123456.789, 1e300];
    for (i, v) in f64s.iter().enumerate() {
        line(&format!("f64_{i}"), |w| prim::write_f64(w, *v));
    }
    let f32s = [0.1f32, 1e-5, 123456.79, 3e20, -2.5, 1.0, f32::NAN, 16777216.0];
    for (i, v) in f32s.iter().enumerate() {
        line(&format!("f32_{i}"), |w| prim::write_f32(w, *v));
    }
    for (i, us) in [1500u64, 50, 7, 2000, 0, 999999].iter().enumerate() {
        line(&format!("us_ms_{i}"), |w| prim::write_us_as_ms(w, *us));
    }
    for (i, us) in [-1500i128, 1500, 0, i128::MIN].iter().enumerate() {
        line(&format!("signed_us_{i}"), |w| prim::write_signed_us_as_ms(w, *us));
    }
    for (i, n) in [42i128, -42, i128::MIN, i128::MAX].iter().enumerate() {
        line(&format!("i128_{i}"), |w| prim::write_i128(w, *n));
    }
    for (i, n) in [0u64, u64::MAX].iter().enumerate() {
        line(&format!("u64_{i}"), |w| prim::write_u64(w, *n));
    }
    line("comma_u64", |w| prim::write_comma_u64(w, 7));
    line("comma_opt_u64_some", |w| prim::write_comma_opt_u64(w, Some(5)));
    line("comma_opt_u64_none", |w| prim::write_comma_opt_u64(w, None));
    line("comma_opt_i64_some", |w| prim::write_comma_opt_i64(w, Some(-3)));
    line("comma_opt_i64_none", |w| prim::write_comma_opt_i64(w, None));
    line("ns_us", |w| prim::write_ns_as_us(w, 1_234_567));
    line("pair_key", |w| prim::write_json_pair_key(w, "a\"b", "c"));
    str_line("json_str", |w| prim::write_json_str(w, "tab\there\u{1}\\\"x\n"));
    for (i, ms) in [1767225600123u64, 0, 253402300799999, 253402300800000].iter().enumerate() {
        line(&format!("iso_{i}"), |w| prim::format_utc_iso8601_ms(w, *ms));
    }
}
