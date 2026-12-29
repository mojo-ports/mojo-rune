// Golden reference: runs upstream stats.rs (Stats::accept, prune and json) over the cases in
// cases.txt and prints one line per case: one 0/1 per accept (1 = logged), then '|', then the
// JSON. Floats are given as bit patterns in cases.txt. The Mojo driver prints the same lines.
// Build: see run.sh, which links upstream stats.rs in as `stats` and compiles this file as the
// crate root, with the upstream rune-json crate as an rlib.
#![allow(dead_code)]

mod stats;

use stats::Stats;
use std::io::Write;

// The items below mirror the upstream crate root (lib.rs) that stats.rs and incident.rs use.
pub(crate) const RECENT: usize = 600;
pub(crate) const WINDOW_MS: u64 = 60_000;
pub(crate) const SLOW_MS: f64 = 1000.0 / 60.0;
pub(crate) const LARGE_BYTES: u64 = 8 << 20;

use rune_json::Value;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) enum Outcome {
    Drawn,
    Unchanged,
    #[default]
    Skipped,
}
impl Outcome {
    pub fn name(self) -> &'static str {
        match self {
            Self::Drawn => "drawn",
            Self::Unchanged => "unchanged",
            Self::Skipped => "skipped",
        }
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct Frame {
    window: u64,
    seq: u64,
    outcome: Outcome,
    update_ms: Option<f64>,
    render_ms: Option<f64>,
    input_to_frame_ms: Option<f64>,
    gpu_ms: Option<f64>,
    allocated_bytes: Option<u64>,
    source: Option<u64>,
}

impl Frame {
    pub fn work_ms(self) -> Option<f64> {
        self.update_ms.zip(self.render_ms).map(|(u, r)| u + r).filter(|v| v.is_finite())
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Sample {
    at_ms: u64,
    frame: Frame,
}

impl Sample {
    fn anomaly(self) -> bool {
        self.frame.work_ms().is_some_and(|ms| ms >= SLOW_MS)
            || self.frame.allocated_bytes.is_some_and(|n| n >= LARGE_BYTES)
    }
    fn json(self) -> Value {
        let f = self.frame;
        obj([
            kv("at_ms", self.at_ms),
            kv("window", f.window),
            kv("source", f.source),
            kv("seq", f.seq),
            kv("outcome", f.outcome.name()),
            kv("update_ms", f.update_ms),
            kv("render_ms", f.render_ms),
            kv("work_ms", f.work_ms()),
            kv("input_to_frame_ms", f.input_to_frame_ms),
            kv("gpu_ms", f.gpu_ms),
            kv("ui_allocated_bytes", f.allocated_bytes),
        ])
    }
}

pub(crate) trait IntoJson {
    fn into_json(self) -> Value;
}
impl IntoJson for Value {
    fn into_json(self) -> Value {
        self
    }
}
impl IntoJson for bool {
    fn into_json(self) -> Value {
        Value::Bool(self)
    }
}
impl IntoJson for u32 {
    fn into_json(self) -> Value {
        Value::from(self)
    }
}
impl IntoJson for u64 {
    fn into_json(self) -> Value {
        Value::from(self)
    }
}
impl IntoJson for usize {
    fn into_json(self) -> Value {
        Value::from(self as u64)
    }
}
impl IntoJson for f64 {
    fn into_json(self) -> Value {
        if self.is_finite() { Value::Float(self) } else { Value::Null }
    }
}
impl IntoJson for &str {
    fn into_json(self) -> Value {
        Value::from(self)
    }
}
impl IntoJson for Vec<Value> {
    fn into_json(self) -> Value {
        Value::Array(self)
    }
}
impl<T: IntoJson> IntoJson for Option<T> {
    fn into_json(self) -> Value {
        self.map_or(Value::Null, IntoJson::into_json)
    }
}

pub(crate) fn kv(key: &'static str, value: impl IntoJson) -> (&'static str, Value) {
    (key, value.into_json())
}

pub(crate) fn obj<const N: usize>(mut entries: [(&'static str, Value); N]) -> Value {
    entries.sort_unstable_by(|a, b| a.0.cmp(b.0));
    Value::Object(entries.into_iter().map(|(k, v)| (String::from(k), v)).collect())
}

fn opt_u(t: &str) -> Option<u64> {
    if t == "-" { None } else { Some(t.parse().unwrap()) }
}

fn opt_f(t: &str) -> Option<f64> {
    if t == "-" { None } else { Some(f64::from_bits(u64::from_str_radix(t, 16).unwrap())) }
}

fn main() {
    let path = std::env::args().nth(1).expect("usage: ref <cases.txt>");
    let text = std::fs::read_to_string(path).unwrap();
    let mut out = String::new();
    for line in text.lines() {
        if line.is_empty() {
            continue;
        }
        let mut stats = Stats::default();
        let mut bits = String::new();
        for op in line.split_whitespace() {
            if let Some(now) = op.strip_prefix("prune:") {
                stats.prune(now.parse().unwrap());
                continue;
            }
            let f: Vec<&str> = op.split(',').collect();
            let frame = Frame {
                window: f[1].parse().unwrap(),
                seq: f[2].parse().unwrap(),
                outcome: match f[3] {
                    "0" => Outcome::Drawn,
                    "1" => Outcome::Unchanged,
                    _ => Outcome::Skipped,
                },
                source: opt_u(f[4]),
                update_ms: opt_f(f[5]),
                render_ms: opt_f(f[6]),
                input_to_frame_ms: opt_f(f[7]),
                gpu_ms: opt_f(f[8]),
                allocated_bytes: opt_u(f[9]),
            };
            let at: u64 = f[0].parse().unwrap();
            bits.push(if stats.accept(Sample { at_ms: at, frame }) { '1' } else { '0' });
        }
        out.push_str(&format!("{}|{}\n", bits, stats.json()));
    }
    std::io::stdout().write_all(out.as_bytes()).unwrap();
}
