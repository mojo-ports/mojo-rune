// Golden driver: prints preset results from upstream rune-knobs presets.rs in a stable text format.
// presets.rs is included as-is. The crate root supplies stub `Knob`, `Group`, `Preset`, `DEFAULT`
// and `Knobs`: `Knob` copies lib.rs's `bounds`, `clamp`, `choice_index` and `choice_value`, and
// `Knobs` copies state.rs's `get`, `set` and `checkpoint` (the value store, without the rest of
// the panel). Build with --edition 2015 and --cfg 'feature="panel"' (the Rust default).
// Mirrors golden.mojo line for line.
#![allow(dead_code)]

use std::collections::{BTreeMap, VecDeque};

pub const DEFAULT: &str = "Default";

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Knob {
    pub name: &'static str,
    pub label: &'static str,
    pub min: f32,
    pub max: f32,
    pub default: f32,
    pub step: f32,
    pub labels: &'static [&'static str],
}

impl Knob {
    pub const fn new(name: &'static str, min: f32, max: f32, default: f32) -> Self {
        Self { name, label: "", min, max, default, step: 0.0, labels: &[] }
    }
    pub const fn step(mut self, step: f32) -> Self {
        self.step = step;
        self
    }
    pub const fn choice(name: &'static str, labels: &'static [&'static str], default: usize) -> Self {
        Self { name, label: "", min: 0.0, max: (labels.len().saturating_sub(1)) as f32, default: default as f32, step: 1.0, labels }
    }
    pub(crate) fn choice_index(&self, v: f32) -> usize {
        let last = self.labels.len().saturating_sub(1);
        if last == 0 || !v.is_finite() || !self.min.is_finite() {
            return 0;
        }
        let offset = (v as f64 - self.min as f64).round();
        if !offset.is_finite() || offset <= 0.0 {
            return 0;
        }
        (offset as usize).min(last)
    }
    pub(crate) fn choice_value(&self, idx: usize) -> f32 {
        if !self.min.is_finite() {
            return self.clamp(self.min);
        }
        let idx = idx.min(self.labels.len().saturating_sub(1));
        self.min + idx as f32
    }
    pub(crate) fn bounds(&self) -> (f32, f32) {
        if self.min.is_nan() || self.max.is_nan() || self.min >= self.max {
            let v = if self.min.is_finite() {
                self.min
            } else if self.max.is_finite() {
                self.max
            } else if self.default.is_finite() {
                self.default
            } else {
                0.0
            };
            return (v, v);
        }
        (self.min.clamp(-f32::MAX, f32::MAX), self.max.clamp(-f32::MAX, f32::MAX))
    }
    pub(crate) fn clamp(&self, v: f32) -> f32 {
        const MAX_EXACT_STEPS: f64 = (1u64 << 52) as f64;
        let (lo, hi) = self.bounds();
        let v = if v.is_nan() { lo } else { v.clamp(lo, hi) };
        if self.min.is_finite() && self.step > 0.0 && self.step.is_finite() {
            let (lo64, hi64, step64, v64) = (lo as f64, hi as f64, self.step as f64, v as f64);
            let steps = (v64 - lo64) / step64;
            let scale = v64.abs().max(lo64.abs());
            if steps.is_finite() && steps.abs() < MAX_EXACT_STEPS && scale / step64 < MAX_EXACT_STEPS {
                let snapped = lo64 + steps.round() * step64;
                if snapped.is_finite() {
                    return snapped.clamp(lo64, hi64) as f32;
                }
            }
        }
        v
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Preset {
    pub name: &'static str,
    pub values: &'static [(&'static str, f32)],
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Group {
    pub name: &'static str,
    pub region: &'static str,
    pub knobs: &'static [Knob],
    pub presets: &'static [Preset],
    pub default_label: &'static str,
    pub under: &'static str,
}

pub type Saved = Vec<(String, BTreeMap<String, f32>)>;

#[derive(Default)]
pub struct Knobs {
    pub values: BTreeMap<String, f32>,
    pub saved: BTreeMap<String, Saved>,
    pub active: BTreeMap<String, String>,
    pub undo: VecDeque<BTreeMap<String, f32>>,
    pub redo: VecDeque<BTreeMap<String, f32>>,
}

impl Knobs {
    pub fn get(&self, k: &Knob) -> f32 {
        k.clamp(self.values.get(k.name).copied().unwrap_or(k.default))
    }
    pub fn set(&mut self, k: &Knob, v: f32) {
        let v = k.clamp(v);
        self.values.insert(k.name.to_owned(), v);
    }
    pub fn checkpoint(&mut self) {
        if self.undo.back() != Some(&self.values) {
            self.undo.push_back(self.values.clone());
            if self.undo.len() > 100 {
                self.undo.pop_front();
            }
        }
        self.redo.clear();
    }
}

#[path = "../../../../../upstream/src/crates/rune-knobs/src/presets.rs"]
mod presets;

const A: Knob = Knob::new("A", 0.0, 10.0, 5.0);
const B: Knob = Knob::new("B", -1.0, 1.0, 0.0).step(0.5);
const C: Knob = Knob::choice("C", &["x", "y", "z"], 0);
const KNOBS: &[Knob] = &[A, B, C];
const WIDE: &[(&str, f32)] = &[("A", 9.0)];
const PRESETS: &[Preset] = &[Preset { name: "Wide", values: WIDE }];
const G: Group = Group { name: "G", region: "g", knobs: KNOBS, presets: PRESETS, default_label: DEFAULT, under: "" };

fn dump(label: &str, k: &Knobs) {
    println!("{}", label);
    println!("{}", k.code(&G));
    println!("active={}", k.active(&G));
}

fn main() {
    let mut k = Knobs::default();
    dump("start", &k);
    k.apply(&G, "Wide");
    dump("apply Wide", &k);
    println!("drifted Wide={}", k.drifted(&G, "Wide"));
    k.set(&A, 2.0);
    println!("drifted Wide={}", k.drifted(&G, "Wide"));
    k.reset(&G);
    dump("reset to Wide", &k);
    k.reset(&G);
    dump("reset to Default", &k);
    k.set(&A, 3.0);
    let name = k.save(&G);
    println!("saved={}", name);
    dump("save", &k);
    k.apply(&G, DEFAULT);
    dump("apply Default", &k);
    k.apply(&G, &name);
    dump("apply saved", &k);
    k.apply(&G, "Missing");
    dump("apply missing", &k);
    k.delete(&G, &name);
    dump("delete saved", &k);
    k.set(&C, 2.0);
    k.set(&B, 0.3);
    dump("set C and B", &k);
}
