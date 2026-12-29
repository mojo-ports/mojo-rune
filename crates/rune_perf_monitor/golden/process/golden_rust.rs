// Golden printer: compiles the upstream process/native.rs unchanged (#[path]) in test mode and prints the same text as golden.mojo.
// Build: rustc --edition 2024 --test -o <scratch>/golden_rust crates/rune_perf_monitor/golden/process/golden_rust.rs
// Run:   <scratch>/golden_rust --nocapture --test-threads=1 | sed 's/^test golden \.\.\. //' | grep '='
// Only the state machine is covered: the worker thread (spawned by Inner::request on a Spawn effect) is never run (thread rule).
// The Spawn effect is observed through the cfg(test) step hook, which returns the generation or None.
// The stub MemorySample stands in for process.rs (which needs procwatch and rune::time).

#![allow(dead_code)]

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MemorySample {
    pub at: u64,
    pub heap_live_bytes: Option<i64>,
}

impl MemorySample {
    fn read() -> Self {
        MemorySample { at: 0, heap_live_bytes: None }
    }
}

#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/process/native.rs"]
mod native;

use native::{Inner, WorkerState};

fn wname(w: WorkerState) -> String {
    match w {
        WorkerState::Stopped => "Stopped".to_string(),
        WorkerState::Idle => "Idle".to_string(),
        WorkerState::Requested => "Requested".to_string(),
        WorkerState::Reading { queued } => format!("Reading(queued={})", queued),
    }
}

fn lname(l: Option<MemorySample>) -> String {
    match l {
        None => "none".to_string(),
        Some(s) => format!(
            "at={} heap={}",
            s.at,
            match s.heap_live_bytes {
                Some(h) => h.to_string(),
                None => "none".to_string(),
            }
        ),
    }
}

fn snap(label: &str, inner: &Inner) {
    println!("{}.subscribers={}", label, inner.subscribers());
    println!("{}.generation={}", label, inner.generation());
    println!("{}.worker={}", label, wname(inner.worker_state()));
    println!("{}.latest={}", label, lname(inner.latest()));
}

fn step(label: &str, inner: &Inner) {
    let spawn = match inner.step_request_for_test() {
        Some(g) => format!("Spawn({})", g),
        None => "none".to_string(),
    };
    println!("{}={}", label, spawn);
}

fn set_worker(inner: &Inner, w: WorkerState) {
    inner.set_worker_state_for_test(w);
}

#[test]
fn golden() {
    let inner = Inner::default();
    let s7 = MemorySample { at: 7, heap_live_bytes: Some(1024) };
    let s9 = MemorySample { at: 9, heap_live_bytes: None };
    let s11 = MemorySample { at: 11, heap_live_bytes: Some(-5) };

    snap("fresh", &inner);
    step("step_no_subs", &inner);

    inner.subscribe();
    snap("subscribed", &inner);
    step("step_spawn", &inner);
    step("step_again", &inner);
    snap("requested", &inner);

    println!("complete_1={}", inner.complete_read(0, s7));
    snap("completed_idle", &inner);

    step("step_wake", &inner);
    set_worker(&inner, WorkerState::Reading { queued: false });
    step("step_queue", &inner);
    snap("reading_queued", &inner);
    println!("complete_2={}", inner.complete_read(0, s9));
    snap("completed_queued", &inner);

    inner.unsubscribe();
    snap("unsubscribed", &inner);
    println!("complete_stopped={}", inner.complete_read(0, s11));
    snap("stopped", &inner);
    step("step_stopped_no_subs", &inner);

    inner.subscribe();
    step("step_respawn", &inner);
    set_worker(&inner, WorkerState::Reading { queued: false });
    println!("complete_stale={}", inner.complete_read(0, s11));
    snap("stale", &inner);
}
