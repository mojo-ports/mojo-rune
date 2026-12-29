// Rust reference printer for memo/cached/vrow (rune_core comes from rune_core_shim.rs, built as an
// rlib by run.sh). Reads cases.txt (path relative to the repo root),
// runs each case through the upstream vrow.rs and prints one line per case: the tag seen inside
// the outer scope, inside the inner scope, after the inner scope, and after the outer scope.
#![allow(dead_code, unused)]

#[path = "../../../../upstream/src/crates/rune-el/src/memo/cached/vrow.rs"]
mod vrow;

use vrow::{
    current_virtual_row, in_virtual_row_eager, in_virtual_row_lazy, in_virtual_row_lazy_bytes,
    virtual_list_seed,
};

fn unhex(s: &str) -> Vec<u8> {
    if s == "-" {
        return Vec::new();
    }
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

struct Spec {
    kind: String,
    tag: u64,
    path: String,
    key: String,
}

fn run_scope<R>(spec: &Spec, f: impl FnOnce() -> R) -> R {
    match spec.kind.as_str() {
        "E" => in_virtual_row_eager(spec.tag, f),
        "L" => {
            let key = String::from_utf8(unhex(&spec.key)).unwrap();
            in_virtual_row_lazy(virtual_list_seed(&String::from_utf8(unhex(&spec.path)).unwrap()), &key, f)
        }
        "B" => in_virtual_row_lazy_bytes(
            virtual_list_seed(&String::from_utf8(unhex(&spec.path)).unwrap()),
            &unhex(&spec.key),
            f,
        ),
        other => panic!("unknown kind {other}"),
    }
}

fn main() {
    let text = std::fs::read_to_string("crates/rune_el/golden/memo_cached_vrow/cases.txt").unwrap();
    for line in text.lines() {
        let f: Vec<&str> = line.split('\t').collect();
        let outer = Spec {
            kind: f[0].to_string(),
            tag: f[1].parse().unwrap(),
            path: f[2].to_string(),
            key: f[3].to_string(),
        };
        let inner = Spec {
            kind: f[4].to_string(),
            tag: f[5].parse().unwrap(),
            path: f[6].to_string(),
            key: f[7].to_string(),
        };
        let (a, b, c) = run_scope(&outer, || {
            let a = current_virtual_row();
            let b = run_scope(&inner, current_virtual_row);
            let c = current_virtual_row();
            (a, b, c)
        });
        let d = current_virtual_row();
        println!("{a} {b} {c} {d}");
    }
}
