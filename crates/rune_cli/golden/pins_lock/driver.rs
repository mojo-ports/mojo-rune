// Reads cases.txt: one case per line, tab-separated fields
//   kind \t lock_hex \t urls \t revs \t required \t wasm
// kind: `check` (check_lock) or `leaks` (find_unused_patch_leaks). Lists are comma-separated, empty
// for an empty list; wasm is `-` for None. Lock text is hex-encoded (UTF-8 bytes).
use std::collections::BTreeSet;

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

fn run_case(n: usize, fields: &[&str]) -> String {
    let kind = fields[0];
    let lock = unhex(fields.get(1).copied().unwrap_or(""));
    let urls: BTreeSet<String> = list(fields.get(2).copied().unwrap_or("")).into_iter().collect();
    let revs: BTreeSet<String> = list(fields.get(3).copied().unwrap_or("")).into_iter().collect();
    let required_owned = list(fields.get(4).copied().unwrap_or(""));
    let required: BTreeSet<&str> = required_owned.iter().map(String::as_str).collect();
    let wasm_field = fields.get(5).copied().unwrap_or("-");
    let wasm = if wasm_field == "-" { None } else { Some(wasm_field) };
    let mut out = String::new();
    match kind {
        "check" => match pins::check(&lock, &urls, &revs, &required, wasm) {
            Ok(problems) => {
                out.push_str(&format!("{n} check Ok {}\n", problems.len()));
                for p in problems {
                    out.push_str(&format!("  P {p}\n"));
                }
            }
            Err(e) => out.push_str(&format!("{n} check Err {e}\n")),
        },
        "leaks" => match pins::leaks(&lock, &urls, &required) {
            Ok(leaks) => {
                out.push_str(&format!("{n} leaks Ok {}\n", leaks.len()));
                for (name, patch, versions) in leaks {
                    out.push_str(&format!("  L {name}|{patch}|{}\n", versions.join(",")));
                }
            }
            Err(e) => out.push_str(&format!("{n} leaks Err {e}\n")),
        },
        other => panic!("unknown kind {other}"),
    }
    out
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
