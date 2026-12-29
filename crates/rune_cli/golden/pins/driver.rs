// Reads cases.txt: one case per line, tab-separated fields
//   rev        \t app_manifest_hex \t pin_rev
//   patches    \t rune_manifest_hex
//   pins       \t app_manifest_hex \t required_csv \t lock_hex \t wasm
// Text fields are hex-encoded UTF-8 bytes (an empty field is the empty string). `lock_hex` and `wasm`
// are `-` for None; `required_csv` is comma-separated, empty for an empty list.
use crate::pins;

fn unhex(s: &str) -> String {
    let bytes: Vec<u8> = (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect();
    String::from_utf8(bytes).unwrap()
}

fn list(s: &str) -> Vec<String> {
    s.split(',').filter(|x| !x.is_empty()).map(str::to_string).collect()
}

fn report(n: usize, kind: &str, result: Result<Vec<String>, String>) -> String {
    match result {
        Ok(items) => {
            let mut out = format!("{n} {kind} Ok {}\n", items.len());
            for item in items {
                out.push_str(&format!("  P {item}\n"));
            }
            out
        }
        Err(e) => format!("{n} {kind} Err {e}\n"),
    }
}

fn run_case(n: usize, fields: &[&str]) -> String {
    let field = |i: usize| fields.get(i).copied().unwrap_or("");
    match fields[0] {
        "rev" => report(n, "rev", pins::check_pinned_rev(&unhex(field(1)), field(2))),
        "patches" => report(n, "patches", pins::required_patches_from_manifest(&unhex(field(1)))),
        "pins" => {
            let required = list(field(2));
            let lock = if field(3) == "-" { None } else { Some(unhex(field(3))) };
            let wasm = if field(4) == "-" { None } else { Some(field(4)) };
            report(
                n,
                "pins",
                pins::check_pins(&unhex(field(1)), &required, lock.as_deref(), wasm),
            )
        }
        other => panic!("unknown kind {other}"),
    }
}

pub fn run(path: &str) {
    let text = std::fs::read_to_string(path).unwrap();
    let mut n = 0;
    for line in text.lines() {
        if line.is_empty() {
            continue;
        }
        n += 1;
        let fields: Vec<&str> = line.split('\t').collect();
        print!("{}", run_case(n, &fields));
    }
}
