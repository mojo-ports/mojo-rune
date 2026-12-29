// Golden printer (spans): compiles the upstream spans/{mod,machine,merge}.rs and stages.rs unchanged (#[path]) and
// prints the same text as golden_spans.mojo (diff them; expect no output).
// Build: rustc --edition 2024 -o <scratch>/golden_spans_rust crates/rune_perf_monitor/golden/spans/golden_spans_rust.rs
// Stubs stand in for the rune and procwatch items the spans sources import: Instant (std), FrameGate (a fixed flag),
// FrameStage (the 24 variants stages.rs matches), StageBoundary, FrameStageEvent accessors and ThreadTraffic.
// Closure entry points (record_host_span, record_host_span_at, record_host_span_with_clock) are not driven: the Mojo port
// has no closures; enter_span_at / exit_span_at are driven instead.

#![allow(dead_code, unused_imports)]

extern crate self as procwatch;
extern crate self as rune;

pub mod alloc {
    #[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
    pub struct ThreadTraffic {
        pub requests: u64,
        pub bytes: u64,
        pub dealloc_bytes: u64,
    }
    impl ThreadTraffic {
        pub fn net_bytes(self) -> i64 {
            (i128::from(self.bytes) - i128::from(self.dealloc_bytes))
                .clamp(i128::from(i64::MIN), i128::from(i64::MAX)) as i64
        }
        pub const fn delta_since(self, start: Self) -> Self {
            Self {
                requests: self.requests.wrapping_sub(start.requests),
                bytes: self.bytes.wrapping_sub(start.bytes),
                dealloc_bytes: self.dealloc_bytes.wrapping_sub(start.dealloc_bytes),
            }
        }
        pub const fn saturating_add(self, other: Self) -> Self {
            Self {
                requests: self.requests.saturating_add(other.requests),
                bytes: self.bytes.saturating_add(other.bytes),
                dealloc_bytes: self.dealloc_bytes.saturating_add(other.dealloc_bytes),
            }
        }
    }
    pub fn thread_traffic() -> Option<ThreadTraffic> {
        None
    }
}

pub mod time {
    pub use std::time::Instant;
    pub fn now() -> Instant {
        Instant::now()
    }
}

/// Fixed-state stand-in for the window's frame gate.
#[derive(Clone, Debug)]
pub struct FrameGate {
    on: bool,
}

impl FrameGate {
    pub fn new(on: bool) -> Self {
        Self { on }
    }
    pub fn enabled(&self) -> bool {
        self.on
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum FrameStage {
    Redraw,
    DisplayLink,
    Acquire,
    Runtime,
    View,
    Commit,
    Layout,
    Text,
    GlyphAtlas,
    Paint,
    Apply,
    Upload,
    Encode,
    Submit,
    Present,
    TextWarm,
    SystemFontFallback,
    Input,
    Motion,
    A11y,
    Poll,
    Damage,
    Occlude,
    Layers,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StageBoundary {
    Begin,
    End,
}

#[derive(Clone, Debug)]
pub struct FrameStageEvent {
    pub(crate) at: std::time::Instant,
    pub(crate) stage: FrameStage,
    pub(crate) boundary: StageBoundary,
    pub(crate) window: Option<std::rc::Rc<str>>,
    pub(crate) seq: Option<u64>,
}

impl FrameStageEvent {
    pub fn at(&self) -> std::time::Instant {
        self.at
    }
    pub fn stage(&self) -> FrameStage {
        self.stage
    }
    pub fn boundary(&self) -> StageBoundary {
        self.boundary
    }
    pub fn window(&self) -> Option<&str> {
        self.window.as_deref()
    }
    pub fn seq(&self) -> Option<u64> {
        self.seq
    }
}

#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/stages.rs"]
mod stages;

#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/spans/mod.rs"]
mod spans;

use spans::{HostAttribution, HostSpanHandle, HostSpanId, HostSpanInvalidReason, HostSpanSummary, HostSpanTable, nanos_to_us_round, nanos_to_us_round_u64};
use std::time::{Duration, Instant};

fn err_str(e: spans::HostSpanError) -> String {
    match e {
        spans::HostSpanError::EmptyTable => "EmptyTable".to_string(),
        spans::HostSpanError::TooManySpans { count, max } => format!("TooManySpans count={} max={}", count, max),
        spans::HostSpanError::EmptyName { index } => format!("EmptyName index={}", index),
        spans::HostSpanError::DuplicateName { first, duplicate } => {
            format!("DuplicateName first={} duplicate={}", first, duplicate)
        }
    }
}

fn reason_str(r: HostSpanInvalidReason) -> &'static str {
    match r {
        HostSpanInvalidReason::NoAttempt => "NoAttempt",
        HostSpanInvalidReason::Interrupted => "Interrupted",
        HostSpanInvalidReason::SequenceMismatch => "SequenceMismatch",
        HostSpanInvalidReason::NonMonotonicTimestamp => "NonMonotonicTimestamp",
        HostSpanInvalidReason::SpanDepthOverflow => "SpanDepthOverflow",
        HostSpanInvalidReason::StageDepthOverflow => "StageDepthOverflow",
        HostSpanInvalidReason::UnknownSpan => "UnknownSpan",
        HostSpanInvalidReason::UnbalancedSpan => "UnbalancedSpan",
        HostSpanInvalidReason::UnbalancedStage => "UnbalancedStage",
    }
}

fn summary_str(label: &str, s: &HostSpanSummary) -> String {
    let stage_us: Vec<String> = s.stage_attributed_us.iter().map(|v| v.to_string()).collect();
    let entries: Vec<String> = s
        .entries()
        .iter()
        .map(|e| format!("{}:{}:{}", e.stage_idx, e.span_id, e.us))
        .collect();
    format!(
        "{} avail len={} omitted={} stage_us={} rt_ns={} np_ns={} poll={} top={} top_us={} total_us={} rt_us={} np_us={} entries={}",
        label,
        s.len,
        s.omitted_us,
        stage_us.join(","),
        s.runtime_attributed_ns,
        s.non_pacing_attributed_ns,
        s.poll_count,
        s.top_system.unwrap_or("none"),
        s.top_system_us,
        s.total_measured_us(),
        s.runtime_attributed_us(),
        s.non_pacing_measured_us(),
        entries.join(";"),
    )
}

fn attr_str(label: &str, a: &HostAttribution) {
    match a {
        HostAttribution::Available(s) => println!("{}", summary_str(label, s)),
        HostAttribution::Unavailable(r) => println!("{}.unavail={}", label, reason_str(*r)),
    }
}

fn post_str(label: &str, p: Option<(Option<u64>, HostSpanSummary)>) {
    match p {
        None => println!("{}=none", label),
        Some((seq, s)) => {
            let seq_s = match seq {
                Some(v) => v.to_string(),
                None => "none".to_string(),
            };
            println!("{}", summary_str(&format!("{}.seq={}", label, seq_s), &s));
        }
    }
}

fn stage(h: &HostSpanHandle, at: Instant, st: FrameStage, b: StageBoundary, seq: Option<u64>) -> Option<(Option<u64>, HostSpanSummary)> {
    h.on_stage_parts(at, st, b, seq)
}

fn main() {
    let base = Instant::now();
    let t = |ns: u64| base + Duration::from_nanos(ns);
    use FrameStage as S;
    use StageBoundary::{Begin as B, End as E};

    // Table validation.
    let names17: Vec<&'static str> = (0..17).map(|i| Box::leak(format!("s{}", i).into_boxed_str()) as &'static str).collect();
    let names17: &'static [&'static str] = Box::leak(names17.into_boxed_slice());
    let cases: [(&str, Result<HostSpanTable, spans::HostSpanError>); 5] = [
        ("empty", HostSpanTable::new(&[])),
        ("many", HostSpanTable::new(names17)),
        ("blank", HostSpanTable::new(&["a", ""])),
        ("dup", HostSpanTable::new(&["a", "b", "a"])),
        ("ok", HostSpanTable::new(&["alpha", "beta", "gamma"])),
    ];
    for (label, r) in cases {
        match r {
            Ok(t) => println!("table.{}=ok len={}", label, t.len()),
            Err(e) => println!("table.{}={}", label, err_str(e)),
        }
    }

    // Integer rounding helpers.
    for ns in [0u128, 499, 500, 1499, 5_000_000_000_000] {
        println!("round.{}={} {}", ns, nanos_to_us_round(ns), nanos_to_us_round_u64(ns));
    }

    let abc: &'static [&'static str] = &["alpha", "beta", "gamma"];

    // S2: nested runtime span, normal Encoded drain.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(1));
    stage(&h, t(1000), S::Runtime, B, Some(1));
    let a = h.enter_span_at(HostSpanId::new(0).unwrap(), t(2000)).unwrap();
    h.exit_span_at(a, t(1_502_000));
    let b = h.enter_span_at(HostSpanId::new(1).unwrap(), t(1_502_000)).unwrap();
    h.exit_span_at(b, t(1_502_700));
    stage(&h, t(1_600_000), S::Runtime, E, Some(1));
    stage(&h, t(1_700_000), S::Redraw, E, Some(1));
    attr_str("s2", &h.take_for_encoded(1));
    attr_str("s2.again", &h.take_for_encoded(1));

    // S3: interrupted attempt.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(2));
    h.on_interrupted();
    attr_str("s3", &h.take_for_encoded(2));

    // S4: sequence mismatch on a nested stage.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(3));
    stage(&h, t(10), S::Runtime, B, Some(9));
    attr_str("s4", &h.take_for_encoded(3));

    // S5: span id valid for the array but outside the table.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(&["x", "y"]).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(4));
    let r = h.enter_span_at(HostSpanId::new(2).unwrap(), t(5));
    println!("s5.enter={}", if r.is_some() { "some" } else { "none" });
    attr_str("s5", &h.take_for_encoded(4));

    // S6: span depth overflow (17th nested enter).
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(5));
    let mut open = Vec::new();
    for i in 0..16u64 {
        open.push(h.enter_span_at(HostSpanId::new(0).unwrap(), t(10 * (i + 1))).unwrap());
    }
    let over = h.enter_span_at(HostSpanId::new(1).unwrap(), t(1000));
    println!("s6.enter17={}", if over.is_some() { "some" } else { "none" });
    attr_str("s6", &h.take_for_encoded(5));

    // S7: unbalanced stage end.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(6));
    stage(&h, t(1), S::Runtime, B, Some(6));
    stage(&h, t(2), S::Text, E, Some(6));
    attr_str("s7", &h.take_for_encoded(6));

    // S8: non-monotonic timestamp.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(100), S::Redraw, B, Some(7));
    stage(&h, t(50), S::Runtime, B, Some(7));
    attr_str("s8", &h.take_for_encoded(7));

    // S9: disabled gate.
    let h = HostSpanHandle::new(FrameGate::new(false), HostSpanTable::new(abc).unwrap());
    let r = h.enter_span_at(HostSpanId::new(0).unwrap(), t(0));
    println!("s9.enter={}", if r.is_some() { "some" } else { "none" });
    attr_str("s9", &h.take_for_encoded(1));

    // S10: detached handle.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    h.detach();
    let r = h.enter_span_at(HostSpanId::new(0).unwrap(), t(0));
    println!("s10.enter={}", if r.is_some() { "some" } else { "none" });
    attr_str("s10", &h.take_for_encoded(1));

    // S11: post-Redraw A11y scope merged into the closed Redraw summary.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    stage(&h, t(0), S::Redraw, B, Some(8));
    stage(&h, t(0), S::Runtime, B, Some(8));
    let a = h.enter_span_at(HostSpanId::new(0).unwrap(), t(100)).unwrap();
    h.exit_span_at(a, t(100_600));
    stage(&h, t(100_600), S::Runtime, E, Some(8));
    stage(&h, t(100_700), S::Redraw, E, Some(8));
    stage(&h, t(100_700), S::A11y, B, None);
    let b = h.enter_span_at(HostSpanId::new(1).unwrap(), t(100_800)).unwrap();
    h.exit_span_at(b, t(101_300));
    stage(&h, t(101_400), S::A11y, E, None);
    attr_str("s11", &h.take_for_encoded(8));

    // S12: post-encoded A11y from Idle, closed by its own End event.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    attr_str("s12.early", &h.take_for_encoded(9));
    post_str("s12.open", stage(&h, t(0), S::A11y, B, Some(9)));
    let g = h.enter_span_at(HostSpanId::new(2).unwrap(), t(10)).unwrap();
    h.exit_span_at(g, t(2010));
    post_str("s12.close", stage(&h, t(2020), S::A11y, E, Some(9)));

    // S13: top-8 truncation across 18 (stage, span) cells, poll passes, system samples, set_table.
    let h = HostSpanHandle::new(FrameGate::new(true), HostSpanTable::new(abc).unwrap());
    println!("s13.set_table={}", h.set_table(HostSpanTable::new(&["q"]).unwrap()));
    println!("s13.set_table_again={}", h.set_table(HostSpanTable::new(&["q"]).unwrap()));
    println!("s13.set_table_abc={}", h.set_table(HostSpanTable::new(abc).unwrap()));
    stage(&h, t(0), S::Redraw, B, Some(10));
    h.record_system_sample("sys_a", Duration::from_nanos(5000));
    h.record_system_sample("sys_b", Duration::from_nanos(9000));
    h.record_system_sample("sys_c", Duration::from_nanos(9000));
    h.record_system_sample("", Duration::from_nanos(99_000));
    let stages13 = [S::Layout, S::Text, S::Paint, S::Encode, S::Submit, S::Apply];
    let mut now: u64 = 10;
    for (si, st) in stages13.iter().enumerate() {
        stage(&h, t(now), *st, B, Some(10));
        for s in 0..3usize {
            let id = HostSpanId::new(s as u8).unwrap();
            let tok = h.enter_span_at(id, t(now)).unwrap();
            let d = 1000 * (si as u64 * 3 + s as u64 + 1) + 7;
            now += d;
            h.exit_span_at(tok, t(now));
        }
        now += 3;
        stage(&h, t(now), *st, E, Some(10));
    }
    h.note_poll_pass();
    h.note_poll_pass();
    h.note_poll_pass();
    stage(&h, t(now + 1), S::Redraw, E, Some(10));
    attr_str("s13", &h.take_for_encoded(10));
    println!("s13.enabled={}", h.is_enabled());
}
