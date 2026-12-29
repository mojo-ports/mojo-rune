// Rust golden printer for crates/rune_layout/store/slot.mojo (upstream store/slot.rs).
// Built by run.sh against a copy of the upstream crate in which pub(crate) and pub(super) items
// are made pub; the upstream sources are never edited. Output must match store_slot_golden.mojo
// line for line. Input: the cases file (argv[1]), one case per line, blank lines skipped.
use rune_layout::style::{
    CACHE_IGNORE_PH, CACHE_IGNORE_PW, CACHE_MAY_CLAMP_PW, DEFAULT_STYLE_FLAGS_U8, STYLE_SIMPLE_BOX,
};
use rune_layout::store::slot::{
    ANCESTORS_STALE_BIT, BoxLayout, CHILD_LEN_MASK, COMMIT_DIRTY_BIT, DEFAULT_STYLE_FLAGS,
    HAS_CTX_BIT, HIDDEN_CLEARED_BIT, MUTATED_BIT, OOF_ONLY_DIRTY_BIT, STYLE_FLAGS_MASK,
    STYLE_FLAGS_SHIFT, STYLE_IGNORES_PH_BIT, STYLE_SIMPLE_BOX_BIT, SlotMeta, ceil_quarter_octave,
    encode_style_flags, finite_inset_side,
};

fn h(v: u32) -> String {
    format!("{:08x}", v)
}

fn b(v: bool) -> &'static str {
    if v { "true" } else { "false" }
}

fn state(m: &SlotMeta) -> String {
    format!(
        "cs={} lf={} cl={} ctx={} mut={} cd={} anc={} oof={} hc={} sf={} cf={} ip={} sb={}",
        h(m.child_start),
        h(m.len_and_flags),
        m.child_len(),
        b(m.has_context()),
        b(m.has_mutated()),
        b(m.is_commit_dirty()),
        b(m.has_ancestors_stale()),
        b(m.is_oof_only_dirty()),
        b(m.is_hidden_cleared()),
        h(m.style_flags()),
        m.cache_flags(),
        b(m.ignores_parent_height()),
        b(m.is_simple_box()),
    )
}

fn box_of(t: &[u32]) -> BoxLayout {
    let f = |i: usize| f32::from_bits(t[i]);
    BoxLayout { x: f(0), y: f(1), w: f(2), h: f(3), inset: [f(4), f(5), f(6), f(7)] }
}

fn run_case(line: &str) -> Option<String> {
    let parts: Vec<&str> = line.split_whitespace().collect();
    let hex = |s: &str| u32::from_str_radix(s, 16).unwrap();
    match parts[0] {
        "K" => {
            let vals: [u64; 17] = [
                DEFAULT_STYLE_FLAGS as u64,
                CHILD_LEN_MASK as u64,
                STYLE_FLAGS_MASK as u64,
                HAS_CTX_BIT as u64,
                MUTATED_BIT as u64,
                COMMIT_DIRTY_BIT as u64,
                ANCESTORS_STALE_BIT as u64,
                OOF_ONLY_DIRTY_BIT as u64,
                HIDDEN_CLEARED_BIT as u64,
                STYLE_FLAGS_SHIFT as u64,
                STYLE_IGNORES_PH_BIT as u64,
                STYLE_SIMPLE_BOX_BIT as u64,
                CACHE_IGNORE_PW as u64,
                CACHE_IGNORE_PH as u64,
                CACHE_MAY_CLAMP_PW as u64,
                STYLE_SIMPLE_BOX as u64,
                DEFAULT_STYLE_FLAGS_U8 as u64,
            ];
            let s: Vec<String> = vals.iter().map(|v| v.to_string()).collect();
            Some(format!("K {}", s.join(" ")))
        }
        "D" => Some(format!("D {}", state(&SlotMeta::EMPTY))),
        "M" => {
            let mut m = SlotMeta { child_start: hex(parts[1]), len_and_flags: hex(parts[2]) };
            let mut out = vec![format!("M {}", state(&m))];
            for op in &parts[3..] {
                if let Some(v) = op.strip_prefix('S') {
                    m.set_style_flags(hex(v));
                    out.push(format!("S {}", state(&m)));
                } else if *op == "C" {
                    m.clear_hidden_cleared();
                    out.push(format!("C {}", state(&m)));
                } else {
                    panic!("bad op {op}");
                }
            }
            Some(out.join("\n"))
        }
        "E" => Some(format!("E {}", h(encode_style_flags(parts[1].parse::<u8>().unwrap())))),
        "I" => Some(format!(
            "I {}",
            h(finite_inset_side(f32::from_bits(hex(parts[1])), f32::from_bits(hex(parts[2]))).to_bits())
        )),
        "B" => {
            let t: Vec<u32> = parts[1..17].iter().map(|s| hex(s)).collect();
            Some(format!("B {}", b(box_of(&t[0..8]).bit_eq(&box_of(&t[8..16])))))
        }
        "Q" => Some(format!("Q {}", ceil_quarter_octave(parts[1].parse::<usize>().unwrap()))),
        other => panic!("unknown case {other}"),
    }
}

fn main() {
    let path = std::env::args().nth(1).expect("cases file");
    let text = std::fs::read_to_string(path).expect("read cases");
    for line in text.lines() {
        if line.trim().is_empty() {
            continue;
        }
        if let Some(out) = run_case(line) {
            println!("{out}");
        }
    }
}
