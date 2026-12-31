//! Golden probe for `values.rs` and `path.rs`. Copied into the svg_sanitize module by run.sh so it
//! can reach the `pub(super)` items. Prints one line per case; the Mojo driver prints the same lines.

use super::path::{parse_fast_f32, read_path_number, validate_path_data};
use super::scratch::AttrBuf;
use super::values::{
    IDENTITY_CTM, PresOutcome, parse_clock, parse_root_dim, push_fmt_num, validate_dasharray_into,
    validate_points_into, validate_preserve_aspect_ratio, validate_presentation_into,
    validate_safe_style, validate_transform_into,
};
use super::{SvgDiagnostic, SvgLimits};

fn fail(e: &SvgDiagnostic) -> String {
    format!(
        "err:{:?}|{}|{}|{}",
        e.kind,
        e.element.as_deref().unwrap_or("-"),
        e.attribute.as_deref().unwrap_or("-"),
        e.message
    )
}

fn bits32(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn bits64(v: f64) -> String {
    format!("{:016x}", v.to_bits())
}

fn fmt_num(v: f32) -> String {
    let mut s = String::new();
    push_fmt_num(&mut s, v);
    s
}

fn strings(items: &[&str]) -> Vec<String> {
    items.iter().map(|s| s.to_string()).collect()
}

fn path_cases() {
    let limits = SvgLimits::default();
    let mut cases = strings(&[
        "M 0 0 L 1 2 Z",
        "  M 0 0 L 1 2 Z  ",
        "m 1 1 2 2 3 3",
        "M0 0L1-2.5.5 3e2",
        "M 0 0 A 5 5 0 015 5",
        "M 0 0 a5 5 0 1 0 10-5 ",
        "M 0 0 C 1 2 3 4 5 6 7 8",
        "M 0 0 Q 1 1 2 2 T 4 4",
        "M 0 0 S 1 1 2 2 3 3",
        "M 0 0 H 5 V 6 h -1 v 2",
        "L 0 0",
        "",
        "   ",
        "M 0 0 @",
        "M 0 0 L 1",
        "M 0 0 A 5 5 0 2 0 1 1",
        "M 0 0 A 5 5 36001 0 0 1 1",
        "M 9999 0",
        "M 0 0 L 4096 0",
        "M 0 0 L 4097 0",
        "M 0 0 1e39 0",
        "M 0 0 Z m 1 1 L 2 2 3 3 Z 4 4",
        "M 0 0 z 5 5",
        "M 0 0 L 1e-3 2.5e+1",
        "M 0x 0",
        "M 1 2 L 3 4 1.5.5",
        "M 0 0 caf\u{e9}",
        "M 1 1 Q 2 2 3 3 1 1 1 1",
        "M 0\u{0c}0",
        "M 0 0 h 1e",
        "M 1-2 3+4 5-6",
    ]);
    cases.push(format!("M 0 0{}", " ".repeat(16400)));
    cases.push(format!("M 0 0{}", " L 1 1".repeat(1100)));
    for (i, c) in cases.iter().enumerate() {
        match validate_path_data(c, &limits) {
            Ok(d) => println!("path#{i} ok|{d}"),
            Err(e) => println!("path#{i} {}", fail(&e)),
        }
    }
}

fn num_cases() {
    let cases = strings(&[
        "0", "-0", "+1.5", "1e3", "12345678901234567890", "0.1", "1.0000001", ".5", "5.", "-",
        "1e", "1e+", "2.5E-3x", "123456789012345678901234567890e-20", "1e-400", "1e400",
        "3.4028236e38", "3.5e38", "1.5e308", "4.9e-324",
    ]);
    for (i, c) in cases.iter().enumerate() {
        match read_path_number(c) {
            Ok((v, pos)) => println!("num#{i} ok|{}@{}", bits64(v), pos),
            Err(e) => println!("num#{i} {}", fail(&e)),
        }
    }
}

fn fast_cases() {
    let cases = strings(&[
        "1", "-1.5", "+0", "-0", "0.0001", "1e-5", "1.25e3", "123456789", "1.234567",
        "1234567.8", "0.1", "3.4e38", "1e10", "1e11", "1e-10", "1e-11", "1.5e", "abc", "", ".",
        " 2.5", "1..2", "1e4096", "0x10", "7e-1", "1.0000000", "16777217", "4.5e-3",
    ]);
    for (i, c) in cases.iter().enumerate() {
        match parse_fast_f32(c) {
            Some(v) => println!("fast#{i} some|{}", bits32(v)),
            None => println!("fast#{i} none"),
        }
    }
}

fn fmt_cases() {
    let values: &[f32] = &[
        0.0,
        -0.0,
        1.0,
        -1.0,
        0.5,
        1.5,
        0.1,
        0.0001,
        0.00001,
        1e-7,
        -2.5e-6,
        123.0,
        1e7,
        16777216.0,
        3.4028235e38,
        1.1754944e-38,
        1e-45,
        0.3333333,
        100.25,
        2.0e-4,
        9.9999e-5,
        1234.5678,
        65536.0,
        0.007,
        4096.0,
        255.0,
        1e20,
        f32::INFINITY,
        f32::NEG_INFINITY,
        f32::NAN,
        -3.25,
    ];
    for (i, v) in values.iter().enumerate() {
        println!("fmt#{i} {}", fmt_num(*v));
    }
}

fn transform_cases() {
    let limits = SvgLimits::default();
    let cases = strings(&[
        "matrix(1 0 0 1 10 20)",
        "translate(10)",
        "translate(10,20)",
        "scale(2)",
        "scale(2 3)",
        "rotate(45)",
        "rotate(90 5 5)",
        "skewX(30)",
        "skewY(-20)",
        "translate(1) scale(2) rotate(30)",
        "matrix(1,0,0,1,0,0),translate(5)",
        "translate( 3 , 4 ) ",
        "",
        "  ",
        "foo(1)",
        "translate(1",
        "translate 1)",
        "matrix(1 2 3)",
        "scale(100)",
        "scale(60) scale(60)",
        "translate(5000)",
        "rotate(40000)",
        "skewX(86)",
        "skewX(-85)",
        "rotate(1 2)",
        "translate(1) translate(1) translate(1) translate(1) translate(1) translate(1) translate(1) translate(1) translate(1)",
        "translate(4000) translate(4000) translate(4000) translate(4000) translate(4000)",
        "rotate(30 1 2 3) scale(0.5 2)",
    ]);
    for (i, c) in cases.iter().enumerate() {
        let mut out = String::new();
        let mut nums = Vec::new();
        match validate_transform_into("g", c, IDENTITY_CTM, &limits, &mut out, &mut nums) {
            Ok(ctm) => {
                let bits: Vec<String> = ctm.iter().map(|v| bits64(*v)).collect();
                println!("xf#{i} ok|{out}|{}", bits.join(","));
            }
            Err(e) => println!("xf#{i} {}", fail(&e)),
        }
    }
}

fn presentation_cases() {
    let limits = SvgLimits::default();
    let pairs: &[(&str, &str)] = &[
        ("fill", "#abc"),
        ("fill", "#abcd"),
        ("fill", "#12345"),
        ("fill", "red"),
        ("fill", "transparent"),
        ("fill", "black"),
        ("fill", "white"),
        ("fill", " currentColor "),
        ("fill", "rgb(255, 0, 128)"),
        ("stroke", "rgba(10,20,30,0.5)"),
        ("stroke", "rgb(256,0,0)"),
        ("stroke", "rgb(1,2)"),
        ("stroke", "rgba(1,2,3,1.5)"),
        ("color", "url(#g)"),
        ("fill", "none"),
        ("stroke-width", "2.5px"),
        ("stroke-width", "-1"),
        ("stroke-width", "300"),
        ("stroke-miterlimit", "0.5"),
        ("stroke-miterlimit", "4"),
        ("stroke-linecap", "round"),
        ("stroke-linecap", "bogus"),
        ("stroke-linejoin", "bevel"),
        ("stroke-dasharray", "4 2"),
        ("stroke-dasharray", "none"),
        ("stroke-dasharray", "0 0"),
        ("stroke-dashoffset", "-5"),
        ("stroke-dashoffset", "2000"),
        ("fill-rule", "evenodd"),
        ("clip-rule", "nonzero"),
        ("opacity", "50%"),
        ("opacity", "1.5"),
        ("fill-opacity", "0.25"),
        ("paint-order", "stroke fill"),
        ("paint-order", "normal"),
        ("paint-order", "fill fill"),
        ("paint-order", ""),
        ("shape-rendering", "crispEdges"),
        ("vector-effect", "non-scaling-stroke"),
        ("visibility", "collapse"),
        ("display", "none"),
        ("display", "inline"),
        ("display", "flex"),
        ("unknown-attr", "x"),
        ("stroke-width", "abc"),
        ("fill", "rgb(1.5, 2, 3)"),
    ];
    for (i, (name, val)) in pairs.iter().enumerate() {
        let mut out = AttrBuf::default();
        let mut nums = Vec::new();
        match validate_presentation_into("path", name, val, &mut out, &mut nums, &limits) {
            Ok(PresOutcome::Unknown) => println!("pres#{i} Unknown"),
            Ok(PresOutcome::Drop) => println!("pres#{i} Drop"),
            Ok(PresOutcome::Emitted) => println!(
                "pres#{i} Emitted|{}={}",
                name,
                out.get(name).unwrap_or("-")
            ),
            Err(e) => println!("pres#{i} {}", fail(&e)),
        }
    }

    let styles: Vec<(&str, String)> = vec![
        ("path", "fill:red;opacity:50%".to_string()),
        ("path", "fill: red ; ; stroke:#000".to_string()),
        ("path", "font-size:12px".to_string()),
        ("path", "fill:red;font-size:12".to_string()),
        ("path", "fill".to_string()),
        ("path", "fill:\\41".to_string()),
        ("path", "fill:red/*x*/".to_string()),
        ("path", "color:var(--a-b_c)".to_string()),
        ("path", "color:var(--)".to_string()),
        ("path", "display:inline;fill:#fff".to_string()),
        ("path", "display:block".to_string()),
        ("path", "display:none".to_string()),
        ("svg", "overflow:hidden".to_string()),
        ("path", "overflow:hidden".to_string()),
        ("path", "stroke-width:1;stroke-linecap:round;fill-rule:evenodd".to_string()),
        ("path", "fill:red;".repeat(33)),
    ];
    for (i, (tag, style)) in styles.iter().enumerate() {
        let mut out = AttrBuf::default();
        let mut nums = Vec::new();
        match validate_safe_style(tag, style, &mut out, &mut nums, &limits) {
            Ok(()) => {
                let parts: Vec<String> = out.iter().map(|(k, v)| format!("{k}={v}")).collect();
                println!("style#{i} ok|{}", parts.join(";"));
            }
            Err(e) => println!("style#{i} {}", fail(&e)),
        }
    }
}

fn dash_and_points_cases() {
    let limits = SvgLimits::default();
    let dashes = strings(&[
        "4 2",
        "4,2",
        "  4,,2 ",
        "none",
        "",
        "0",
        "0 0",
        "0.2",
        "0.1 0.1",
        "1e1 2",
        "-1",
        "2000",
        "1.5 abc",
        "3px 4px",
    ]);
    let mut dashes = dashes;
    dashes.push("1 ".repeat(33));
    for (i, c) in dashes.iter().enumerate() {
        let mut out = String::new();
        match validate_dasharray_into("path", c, &limits, &mut out) {
            Ok(()) => println!("dash#{i} ok|{out}"),
            Err(e) => println!("dash#{i} {}", fail(&e)),
        }
    }

    let mut points = strings(&[
        "0,0 10,0 10,10",
        "0 0 1 1",
        "1,2,3",
        "0 0",
        "0 0 1 1 2 2 3 3",
        "-4096 0 4096 0",
        "0 0 4097 0",
        "a b c d",
        "0 0 1 1 2",
    ]);
    points.push("1 ".repeat(9000));
    points.push(format!("0 0 {}", "1 1 ".repeat(300)));
    for (i, c) in points.iter().enumerate() {
        let mut out = String::new();
        let mut nums = Vec::new();
        match validate_points_into("polygon", c, &limits, &mut out, &mut nums) {
            Ok(()) => println!("pts#{i} ok|{out}"),
            Err(e) => println!("pts#{i} {}", fail(&e)),
        }
    }
}

fn root_and_clock_cases() {
    let limits = SvgLimits::default();
    let dims = [
        "24", "24px", " 32 ", "50%", "0%", "1000%", "1001%", "0.5", "0", "4096", "4097", "abc",
        "NaN", "inf", "1e2px", "12px px", "100 %", "1",
    ];
    for (i, c) in dims.iter().enumerate() {
        match parse_root_dim("width", c, &limits) {
            Ok(Some(v)) => println!("dim#{i} val|{}", bits32(v)),
            Ok(None) => println!("dim#{i} pct"),
            Err(e) => println!("dim#{i} {}", fail(&e)),
        }
    }

    let clocks = [
        "1s", "500ms", "2min", "1h", "3", "1.5s", "-2s", "x", "10ms", "1.5h", "0.5min", "2 s",
        "5m", "1e3ms",
    ];
    for (i, c) in clocks.iter().enumerate() {
        match parse_clock("g", "begin", c) {
            Ok(v) => println!("clk#{i} val|{}", bits32(v)),
            Err(e) => println!("clk#{i} {}", fail(&e)),
        }
    }

    let ratios = [
        "xMidYMid",
        "xMinYMax slice",
        "none",
        "none meet",
        "xMidYMid  meet",
        "xMidYMid meet extra",
        "",
        "foo",
        "xMinYMin fill",
        " xMaxYMax  ",
    ];
    for (i, c) in ratios.iter().enumerate() {
        match validate_preserve_aspect_ratio(c) {
            Ok(()) => println!("par#{i} ok"),
            Err(e) => println!("par#{i} {}", fail(&e)),
        }
    }
}

// Deterministic generated cases: a fixed LCG (modulus 2^31) drives the same inputs in the Mojo
// driver, so the goldens cover 1000 generated cases on top of the hand-written ones above.
fn lcg(s: &mut u64) -> u64 {
    *s = (*s * 1103515245 + 12345) % 2147483648;
    *s >> 8
}

fn gen_number(s: &mut u64) -> String {
    let mut out = String::new();
    match lcg(s) % 3 {
        0 => {}
        1 => out.push('-'),
        _ => out.push('+'),
    }
    let int_len = lcg(s) % 6;
    for _ in 0..int_len {
        out.push_str(&(lcg(s) % 10).to_string());
    }
    if lcg(s) % 2 == 0 {
        out.push('.');
        let frac_len = lcg(s) % 5;
        for _ in 0..frac_len {
            out.push_str(&(lcg(s) % 10).to_string());
        }
    }
    if lcg(s) % 3 == 0 {
        out.push('e');
        match lcg(s) % 3 {
            0 => {}
            1 => out.push('-'),
            _ => out.push('+'),
        }
        let exp_len = 1 + lcg(s) % 3;
        for _ in 0..exp_len {
            out.push_str(&(lcg(s) % 10).to_string());
        }
    }
    out
}

fn generated_cases() {
    let mut s: u64 = 20261230;
    for i in 0..400 {
        let c = gen_number(&mut s);
        match read_path_number(&c) {
            Ok((v, pos)) => println!("gennum#{i} ok|{}@{}", bits64(v), pos),
            Err(e) => println!("gennum#{i} {}", fail(&e)),
        }
    }
    for i in 0..300 {
        let c = gen_number(&mut s);
        match parse_fast_f32(&c) {
            Some(v) => println!("genfast#{i} some|{}", bits32(v)),
            None => println!("genfast#{i} none"),
        }
    }
    for i in 0..300 {
        let k = lcg(&mut s) as f32;
        let shift = lcg(&mut s) % 32;
        let mut v = k / ((1u64 << shift) as f32);
        if lcg(&mut s) % 2 == 1 {
            v = -v;
        }
        println!("genfmt#{i} {}", fmt_num(v));
    }
}

pub fn run() {
    path_cases();
    num_cases();
    fast_cases();
    fmt_cases();
    transform_cases();
    presentation_cases();
    dash_and_points_cases();
    root_and_clock_cases();
    generated_cases();
}
