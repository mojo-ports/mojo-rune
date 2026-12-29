// Golden printer (stages): compiles the upstream stages.rs unchanged (#[path]) and prints the same text as golden_stages.mojo.
// Build: rustc --edition 2024 -o <scratch>/golden_stages_rust crates/rune_perf_monitor/golden/process/golden_stages_rust.rs
// Stubs stand in for the rune and procwatch items stages.rs imports: FrameStage (the 24 variants stages.rs matches),
// StageBoundary, FrameStageEvent accessors, Instant and ThreadTraffic. thread_traffic() is None, so the allocation
// branches of the AttemptReducer are not exercised (the timing branches are).

#![allow(dead_code, unused_imports)]

// `procwatch::` and `rune::` in stages.rs resolve to this crate root (extern crate self as ...).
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
    /// Thread counters are not available to the golden (Mojo has no thread allocator hook).
    pub fn thread_traffic() -> Option<ThreadTraffic> {
        None
    }
}

pub mod time {
    pub use std::time::Instant;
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

use stages::{StageAlloc, StageGroup, StageTimes};
use std::time::Duration;

const ALL: [FrameStage; 24] = [
    FrameStage::Redraw,
    FrameStage::DisplayLink,
    FrameStage::Acquire,
    FrameStage::Runtime,
    FrameStage::View,
    FrameStage::Commit,
    FrameStage::Layout,
    FrameStage::Text,
    FrameStage::GlyphAtlas,
    FrameStage::Paint,
    FrameStage::Apply,
    FrameStage::Upload,
    FrameStage::Encode,
    FrameStage::Submit,
    FrameStage::Present,
    FrameStage::TextWarm,
    FrameStage::SystemFontFallback,
    FrameStage::Input,
    FrameStage::Motion,
    FrameStage::A11y,
    FrameStage::Poll,
    FrameStage::Damage,
    FrameStage::Occlude,
    FrameStage::Layers,
];

const GROUPS: [StageGroup; 8] = [
    StageGroup::Host,
    StageGroup::View,
    StageGroup::Layout,
    StageGroup::Text,
    StageGroup::Paint,
    StageGroup::EncodeSubmit,
    StageGroup::Pacing,
    StageGroup::Other,
];

fn opt_name(s: Option<FrameStage>) -> String {
    match s {
        Some(s) => stages::stage_name(s).to_string(),
        None => "none".to_string(),
    }
}

fn fmt_opt(o: Option<u64>) -> String {
    match o {
        Some(v) => format!("Some({})", v),
        None => "None".to_string(),
    }
}

fn post_str(o: Option<stages::PostFrameA11y>) -> String {
    match o {
        None => "none".to_string(),
        Some(p) => format!(
            "Some(seq={} dur={} ui={})",
            fmt_opt(p.seq),
            p.dur.as_nanos(),
            p.ui_alloc.is_some()
        ),
    }
}

fn take_lines(label: &str, take: (Option<StageTimes>, Option<StageAlloc>, Option<procwatch::alloc::ThreadTraffic>)) {
    let (t, a, u) = take;
    match t {
        None => println!("{}.times=none", label),
        Some(t) => println!(
            "{}.times=redraw={} runtime={} text={} a11y={} paint={} other={}",
            label,
            t.get(FrameStage::Redraw).as_nanos(),
            t.get(FrameStage::Runtime).as_nanos(),
            t.get(FrameStage::Text).as_nanos(),
            t.get(FrameStage::A11y).as_nanos(),
            t.get(FrameStage::Paint).as_nanos(),
            t.other().as_nanos()
        ),
    }
    println!("{}.stage_alloc={} ui={}", label, a.is_some(), u.is_some());
}

fn reducer_run() {
    let base = std::time::Instant::now();
    let at = |n: u64| base + Duration::from_nanos(n);
    let mut r = stages::AttemptReducer::default();
    let b = StageBoundary::Begin;
    let e = StageBoundary::End;

    // Attempt 1: Redraw > Runtime > Text, closed and taken.
    let steps: [(&str, u64, FrameStage, StageBoundary, u64); 5] = [
        ("a1_redraw_begin", 0, FrameStage::Redraw, b, 1),
        ("a1_runtime_begin", 10, FrameStage::Runtime, b, 1),
        ("a1_text_begin", 12, FrameStage::Text, b, 1),
        ("a1_text_end", 20, FrameStage::Text, e, 1),
        ("a1_runtime_end", 30, FrameStage::Runtime, e, 1),
    ];
    for (label, n, st, bd, seq) in steps {
        println!("{}={}", label, post_str(r.on_stage_parts(at(n), st, bd, Some(seq))));
    }
    println!("a1_redraw_end={}", post_str(r.on_stage_parts(at(40), FrameStage::Redraw, e, Some(1))));
    take_lines("a1_take", r.take_for_encoded(1));
    take_lines("a1_take_again", r.take_for_encoded(1));

    // Attempt 2: interrupted while collecting, then the late end is ignored and the take consumes Invalid.
    println!("a2_redraw_begin={}", post_str(r.on_stage_parts(at(100), FrameStage::Redraw, b, Some(2))));
    println!("a2_paint_begin={}", post_str(r.on_stage_parts(at(105), FrameStage::Paint, b, Some(2))));
    r.on_interrupted();
    println!("a2_paint_end={}", post_str(r.on_stage_parts(at(110), FrameStage::Paint, e, Some(2))));
    take_lines("a2_take", r.take_for_encoded(2));

    // Attempt 3: post-frame A11y (no collecting attempt) is returned to the caller.
    println!("a3_a11y_begin={}", post_str(r.on_stage_parts(at(200), FrameStage::A11y, b, Some(3))));
    println!("a3_a11y_end={}", post_str(r.on_stage_parts(at(215), FrameStage::A11y, e, Some(3))));
    println!("a3_a11y_orphan_end={}", post_str(r.on_stage_parts(at(220), FrameStage::A11y, e, Some(3))));

    // Attempt 4: a seq mismatch invalidates the active attempt.
    println!("a4_redraw_begin={}", post_str(r.on_stage_parts(at(300), FrameStage::Redraw, b, Some(4))));
    println!("a4_runtime_begin_other_seq={}", post_str(r.on_stage_parts(at(301), FrameStage::Runtime, b, Some(5))));
    take_lines("a4_take", r.take_for_encoded(4));

    // Attempt 5: an end for the wrong stage invalidates the attempt.
    println!("a5_redraw_begin={}", post_str(r.on_stage_parts(at(400), FrameStage::Redraw, b, Some(6))));
    println!("a5_text_begin={}", post_str(r.on_stage_parts(at(401), FrameStage::Text, b, Some(6))));
    println!("a5_runtime_end={}", post_str(r.on_stage_parts(at(402), FrameStage::Runtime, e, Some(6))));
    take_lines("a5_take", r.take_for_encoded(6));

    // Attempt 6: A11y nested inside a collecting attempt is an ordinary stage.
    println!("a6_redraw_begin={}", post_str(r.on_stage_parts(at(500), FrameStage::Redraw, b, Some(7))));
    println!("a6_a11y_begin={}", post_str(r.on_stage_parts(at(505), FrameStage::A11y, b, Some(7))));
    println!("a6_a11y_end={}", post_str(r.on_stage_parts(at(520), FrameStage::A11y, e, Some(7))));
    println!("a6_redraw_end={}", post_str(r.on_stage_parts(at(530), FrameStage::Redraw, e, Some(7))));
    take_lines("a6_take", r.take_for_encoded(7));
}

fn main() {
    for i in 0..=25 {
        println!("name_{}={}", i, stages::stage_name_by_index(i));
    }
    println!("export_stage_count={}", stages::EXPORT_STAGE_COUNT);

    for (i, s) in ALL.iter().enumerate() {
        println!(
            "stage_{}={} index={:?} group={:?}",
            i,
            stages::stage_name(*s),
            stages::stage_index(*s),
            stages::default_stage_group(*s)
        );
    }

    let mut t = StageTimes::default();
    t.add_stage(FrameStage::Runtime, Duration::from_nanos(1500));
    t.add_stage(FrameStage::Text, Duration::from_nanos(250));
    t.add_stage(FrameStage::Present, Duration::from_nanos(40));
    t.add_stage(FrameStage::Redraw, Duration::from_nanos(9));
    t.add_stage(FrameStage::Layers, Duration::from_nanos(77));
    t.add_stage(FrameStage::Paint, Duration::from_nanos(600));
    t.add_stage(FrameStage::Paint, Duration::from_nanos(1u64 << 40));
    println!("text_ns={}", t.get(FrameStage::Text).as_nanos());
    println!("paint_ns={}", t.get(FrameStage::Paint).as_nanos());
    println!("other_ns={}", t.other().as_nanos());
    println!("pacing_ns={}", t.pacing_calls().as_nanos());
    println!("largest_non_pacing={}", opt_name(t.largest_non_pacing_stage()));
    println!("total_ns={}", t.total_exclusive_nanos());
    println!("work_ns={}", t.work_exclusive_nanos());
    for g in GROUPS.iter() {
        println!(
            "group_{:?}_ns={} largest={}",
            g,
            t.group(*g).as_nanos(),
            opt_name(t.largest_in(*g))
        );
    }
    let mut known = [0u128; 24];
    known[0] = 300;
    known[3] = 901;
    let m = StageTimes::from_mean_nanos(&known, 99, 3);
    println!("mean_redraw_ns={}", m.get(FrameStage::Redraw).as_nanos());
    println!("mean_runtime_ns={}", m.get(FrameStage::Runtime).as_nanos());
    println!("mean_other_ns={}", m.other().as_nanos());
    println!("mean_total_ns={}", m.total_exclusive_nanos());

    let mut a = StageAlloc::default();
    a.add_stage(FrameStage::Text, 100, -20);
    a.add_stage(FrameStage::Text, 50, 5);
    a.add_stage(FrameStage::Paint, 1u64 << 40, -(1i64 << 40));
    a.add_stage(FrameStage::Paint, 7, -1);
    let mut b = StageAlloc::default();
    b.add_stage(FrameStage::Text, 1, 2);
    b.add_stage(FrameStage::Layers, 3, -4);
    a.merge(&b);
    let tix = stages::stage_index(FrameStage::Text).unwrap();
    let (tg, tn) = a.slot(tix);
    println!("alloc_text_gross={} net={}", tg, tn);
    let pix = stages::stage_index(FrameStage::Paint).unwrap();
    let (pg, pn) = a.slot(pix);
    println!("alloc_paint_gross={} net={}", pg, pn);
    let lix = stages::stage_index(FrameStage::Layers).unwrap();
    let (lg, ln) = a.slot(lix);
    println!("alloc_layers_gross={} net={}", lg, ln);
    let rix = stages::stage_index(FrameStage::Redraw).unwrap();
    let (rg, rn) = a.slot(rix);
    println!("alloc_redraw_gross={} net={}", rg, rn);

    reducer_run();
}
