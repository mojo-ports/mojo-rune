// Golden driver for el/virtual_list/extent_index/gens and tree (upstream rune-el).
// Includes the upstream files unchanged; prints the same lines as gens_golden.mojo.
#![allow(dead_code, unused)]

#[path = "../../../../upstream/src/crates/rune-el/src/el/virtual_list/extent_index/tree.rs"]
mod tree;
#[path = "../../../../upstream/src/crates/rune-el/src/el/virtual_list/extent_index/gens.rs"]
mod gens;

use gens::{
    LeafGens, first_stale_in_node, last_stale_in_node, merge_leaf_runs, normalize_generations_in_node,
    raw_extent_and_gen,
};
use std::ops::Range;
use tree::{
    Node, Run, build_tree_coalesced, extend_first_if_same, extend_last_if_same, join_opt,
    push_coalesced, set_run_in_node, split_tree,
};

const EXTS: [f64; 5] = [-1.0, 0.0, 1.5, 2.0, 0.25];

struct Lcg(u64);

impl Lcg {
    fn next(&mut self) -> u64 {
        self.0 = (self.0 * 1103515245 + 12345) % 2147483648;
        self.0
    }
    fn below(&mut self, n: u64) -> u64 {
        self.next() % n
    }
}

fn show_gens(g: &LeafGens, n: usize) -> String {
    match g {
        LeafGens::Uniform(x) => format!("U{x}/{n}"),
        LeafGens::Mixed(v) => format!(
            "M[{}]",
            v.iter().map(|x| x.to_string()).collect::<Vec<_>>().join(",")
        ),
    }
}

fn show_runs(runs: &[Run]) -> String {
    runs.iter()
        .map(|r| format!("{}:{}", r.count, r.extent.to_bits()))
        .collect::<Vec<_>>()
        .join(",")
}

fn opt_range(o: Option<(Range<usize>, u32)>) -> String {
    match o {
        Some((r, g)) => format!("{}..{}@{}", r.start, r.end, g),
        None => "-".to_string(),
    }
}

fn opt_range2(o: Option<Range<usize>>) -> String {
    match o {
        Some(r) => format!("{}..{}", r.start, r.end),
        None => "-".to_string(),
    }
}

fn summary_line(n: &Node) -> String {
    let s = n.summary();
    format!(
        "count={} default={} custom={} min_gen={}",
        s.count,
        s.default_count,
        s.custom_extent.to_bits(),
        s.min_gen
    )
}

fn dump(root: &Node) -> String {
    let n = root.summary().count;
    let mut out: Vec<String> = Vec::new();
    let mut cur: Option<(u64, u32, usize)> = None;
    for i in 0..n {
        let (e, g) = raw_extent_and_gen(root, i).expect("in range");
        let key = e.to_bits();
        match cur {
            Some((k, gg, len)) if k == key && gg == g => cur = Some((k, gg, len + 1)),
            Some((k, gg, len)) => {
                out.push(format!("{k}:{gg}x{len}"));
                cur = Some((key, g, 1));
            }
            None => cur = Some((key, g, 1)),
        }
    }
    if let Some((k, gg, len)) = cur {
        out.push(format!("{k}:{gg}x{len}"));
    }
    out.join(";")
}

fn gens_fuzz(seed: u64, steps: usize) {
    let mut rng = Lcg(seed);
    let mut n: usize = 5;
    let mut g = LeafGens::Uniform(0);
    println!("gens seed {seed} start {}", show_gens(&g, n));
    for step in 0..steps {
        let op = rng.below(7);
        match op {
            0 => {
                if n > 0 {
                    let idx = rng.below(n as u64) as usize;
                    let gn = rng.below(3) as u32;
                    g.set(n, idx, gn);
                }
            }
            1 => {
                let idx = rng.below(n as u64 + 1) as usize;
                let gn = rng.below(3) as u32;
                g.insert(n, idx, gn);
                n += 1;
            }
            2 => {
                if n > 0 {
                    let idx = rng.below(n as u64) as usize;
                    g.remove(idx);
                    n -= 1;
                }
            }
            3 => {
                let idx = rng.below(n as u64 + 1) as usize;
                let f = rng.below(3) as u32;
                let s = rng.below(3) as u32;
                g.splice_two(n, idx, f, s);
                n += 2;
            }
            4 => {
                let mid = rng.below(n as u64 + 1) as usize;
                let right = g.split_off(mid);
                let right_n = n - mid;
                println!("  split right {}", show_gens(&right, right_n));
                n = mid;
            }
            5 => {
                let skip = rng.below(2) == 1;
                let (other, other_len) = if rng.below(2) == 0 {
                    let len = rng.below(6) as usize;
                    (LeafGens::Uniform(rng.below(3) as u32), len)
                } else {
                    let len = rng.below(6) as usize;
                    let v: Vec<u32> = (0..len).map(|_| rng.below(3) as u32).collect();
                    (LeafGens::Mixed(v), len)
                };
                let before = n;
                g.append_from(n, other, other_len, skip);
                let take = if skip { other_len.saturating_sub(1) } else { other_len };
                n += take;
                let _ = before;
            }
            _ => g.collapse(),
        }
        println!("{step} op{op} n={n} {}", show_gens(&g, n));
    }
}

fn merge_fuzz(seed: u64, cases: usize) {
    let mut rng = Lcg(seed);
    for c in 0..cases {
        let mut mk_runs = |rng: &mut Lcg, len: usize| -> Vec<Run> {
            (0..len)
                .map(|_| Run {
                    count: 1 + rng.below(3) as usize,
                    extent: EXTS[rng.below(EXTS.len() as u64) as usize],
                })
                .collect()
        };
        let a_len = rng.below(70) as usize;
        let b_len = rng.below(70) as usize;
        let a_runs = mk_runs(&mut rng, a_len);
        let b_runs = mk_runs(&mut rng, b_len);
        let mk_gens = |rng: &mut Lcg, len: usize| -> LeafGens {
            if rng.below(2) == 0 {
                LeafGens::Uniform(rng.below(2) as u32)
            } else {
                LeafGens::Mixed((0..len).map(|_| rng.below(2) as u32).collect())
            }
        };
        let a_gens = mk_gens(&mut rng, a_len);
        let b_gens = mk_gens(&mut rng, b_len);
        let a_disp = show_gens(&a_gens, a_len);
        let b_disp = show_gens(&b_gens, b_len);
        match merge_leaf_runs(a_runs, a_gens, b_runs, b_gens) {
            tree_merged => {
                let (name, runs, gens) = match tree_merged {
                    gens::MergedLeaf::One(r, g) => ("One", r, g),
                    gens::MergedLeaf::Two(r, g, _, _) => ("Two", r, g),
                };
                println!("merge {c} {a_disp} {b_disp} -> {name} {} {}", show_runs(&runs), show_gens(&gens, runs.len()));
            }
        }
    }
}

fn tree_fuzz(seed: u64, n_rows: usize, steps: usize) {
    let mut rng = Lcg(seed);
    let mut runs: Vec<Run> = Vec::new();
    let mut total = 0usize;
    while total < n_rows {
        let c = (1 + rng.below(4) as usize).min(n_rows - total);
        let e = EXTS[rng.below(EXTS.len() as u64) as usize];
        push_coalesced(&mut runs, Run { count: c, extent: e });
        total += c;
    }
    let mut root: Option<Node> = build_tree_coalesced(&runs, 0);
    println!("tree seed {seed} rows {n_rows} runs {}", show_runs(&runs));
    for step in 0..steps {
        let op = rng.below(10);
        let n = root.as_ref().unwrap().summary().count;
        match op {
            0..=4 => {
                let idx = rng.below(n as u64) as usize;
                let raw = EXTS[rng.below(EXTS.len() as u64) as usize];
                let gn = rng.below(3) as u32;
                let mut r = root.take().unwrap();
                let (old, split) = set_run_in_node(&mut r, idx, raw, gn, true);
                if let Some(s) = split {
                    let h = r.height() + 1;
                    r = Node::internal(h, vec![r, s]);
                }
                root = Some(r);
                println!("{step} set idx={idx} raw={} gn={gn} old={} | {} | {}", raw.to_bits(), old.to_bits(), summary_line(root.as_ref().unwrap()), dump(root.as_ref().unwrap()));
            }
            5 => {
                let at = rng.below(n as u64 + 1) as usize;
                let r = root.take().unwrap();
                let (l, rt) = split_tree(r, at);
                let ls = l.as_ref().map(summary_line).unwrap_or("-".into());
                let rs = rt.as_ref().map(summary_line).unwrap_or("-".into());
                root = join_opt(l, rt);
                match &root {
                    Some(r) => println!("{step} split at={at} left[{ls}] right[{rs}] | {} | {}", summary_line(r), dump(r)),
                    None => println!("{step} split at={at} empty"),
                }
            }
            6 => {
                let c = 1 + rng.below(3) as usize;
                let e = EXTS[rng.below(EXTS.len() as u64) as usize];
                let gn = rng.below(3) as u32;
                let r = root.as_mut().unwrap();
                let ok = extend_last_if_same(r, Run { count: c, extent: e }, gn);
                println!("{step} extend_last c={c} e={} gn={gn} ok={ok} | {} | {}", e.to_bits(), summary_line(r), dump(r));
            }
            7 => {
                let c = 1 + rng.below(3) as usize;
                let e = EXTS[rng.below(EXTS.len() as u64) as usize];
                let gn = rng.below(3) as u32;
                let r = root.as_mut().unwrap();
                let ok = extend_first_if_same(r, Run { count: c, extent: e }, gn);
                println!("{step} extend_first c={c} e={} gn={gn} ok={ok} | {} | {}", e.to_bits(), summary_line(r), dump(r));
            }
            8 => {
                let cur = rng.below(3) as u32;
                let r = root.as_mut().unwrap();
                normalize_generations_in_node(r, cur);
                println!("{step} normalize cur={cur} | {} | {}", summary_line(r), dump(r));
            }
            _ => {
                let cur = rng.below(3) as u32;
                let a = rng.below(n as u64 + 1) as usize;
                let b = rng.below(n as u64 + 1) as usize;
                let (qs, qe) = if a <= b { (a, b) } else { (b, a) };
                let r = root.as_ref().unwrap();
                let f = first_stale_in_node(r, 0, qs..qe, cur);
                let l = last_stale_in_node(r, 0, qs..qe, cur);
                println!("{step} stale q={qs}..{qe} cur={cur} first={} last={}", opt_range(f), opt_range2(l));
            }
        }
    }
}

fn main() {
    for seed in 1..=6u64 {
        gens_fuzz(seed, 200);
    }
    merge_fuzz(9, 40);
    for seed in 1..=8u64 {
        tree_fuzz(seed, 200, 60);
    }
}
