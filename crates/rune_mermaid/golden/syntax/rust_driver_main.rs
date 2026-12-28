#![allow(dead_code, unused)]
// Golden driver: for each corpus line prints hex-encoded syntax.rs results (see driver.mojo).
// Build: rustc -O -o <bin> rust_driver_main.rs. Run: <bin> <corpus>.
#[path = "../../../../upstream/src/crates/rune-mermaid/src/syntax.rs"]
mod syntax;

use syntax::*;

fn hx(s: &str) -> String {
    let mut out = String::new();
    for b in s.as_bytes() {
        push_hex_byte(&mut out, *b);
    }
    out
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).unwrap();
    for line in text.lines() {
        let mut fields: Vec<String> = Vec::new();
        fields.push(hx(&clean(line)));
        fields.push(hx(&clean_quoted(line)));
        fields.push(hx(keyword(line)));
        fields.push(match if line.starts_with("title") { parse_title_rest(line) } else { None } {
            Some(t) => format!("S{}", hx(&t)),
            None => "N".to_string(),
        });
        let stmts: Vec<String> = statements(line).iter().map(|s| s.to_string()).collect();
        fields.push(hx(&stmts.join("\u{1f}")));
        fields.push(match parse_f32(line) {
            Some(v) => format!("F{:08x}", v.to_bits()),
            None => "N".to_string(),
        });
        let f64v = parse_f64(line);
        fields.push(match f64v {
            Some(v) => format!("F{:016x}", v.to_bits()),
            None => "N".to_string(),
        });
        if let Some(v) = f64v {
            for d in [0u8, 2, 9] {
                let mut out = String::new();
                push_trimmed_fixed(&mut out, v, d);
                fields.push(hx(&out));
            }
            fields.push(format!("{:016x}", floor_pow10(v).to_bits()));
        }
        println!("{}", fields.join("\t"));
    }
}
