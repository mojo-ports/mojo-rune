// Split golden (steps 129.64): Rust printer for SplitError Display and Debug, and for SplitLoader state
// traces, with the upstream sources included unchanged. golden.mojo prints the same text; the diff must be empty.
#[path = "../../../../../upstream/src/crates/rune/src/split/error.rs"]
mod error;
#[path = "../../../../../upstream/src/crates/rune/src/split/hook.rs"]
mod hook;
#[path = "../../../../../upstream/src/crates/rune/src/split/loader.rs"]
mod loader;

pub use rune_core::Waker;

use error::SplitError;
use loader::{
    ChunkState, SplitEffect, SplitLoader, is_valid_build_id, set_stale_build_waker, stale_build,
    validate_chunk_build_id,
};
use rune_core::machine::{Attempt, Effects};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};

const MAIN: &str = "0123456789abcdef";
const BAD: &str = "fedcba9876543210";

fn state_text(s: &ChunkState) -> String {
    match s {
        ChunkState::Unloaded => "unloaded".to_string(),
        ChunkState::Loading { attempt, waiters } => {
            format!("loading attempt={} waiters={}", attempt.0, waiters)
        }
        ChunkState::Loaded => "loaded".to_string(),
    }
}

fn deadline_text(d: Option<f64>) -> String {
    match d {
        Some(v) => format!("Some({})", v as i64),
        None => "None".to_string(),
    }
}

fn emit(effects: Effects<SplitEffect>) {
    for e in effects {
        match e {
            SplitEffect::StartFetch { chunk, attempt, deadline_at } => {
                println!("start {} attempt={} deadline={}", chunk, attempt.0, deadline_at as i64)
            }
            SplitEffect::WakeAt { chunk, attempt, deadline_at } => {
                println!("wake {} attempt={} at={}", chunk, attempt.0, deadline_at as i64)
            }
            SplitEffect::Resolve { caller, chunk, result } => match result {
                Ok(()) => println!("resolve caller={} chunk={} ok", caller.0, chunk),
                Err(err) => println!("resolve caller={} chunk={} err {:?}", caller.0, chunk, err),
            },
        }
    }
}

fn trace_loader() {
    let mut l = SplitLoader::new(MAIN);
    println!("deadline {}", l.deadline().as_secs_f64() as i64);
    println!("valid main {}", is_valid_build_id(MAIN));
    println!("valid upper {}", is_valid_build_id("0123456789ABCDEF"));
    println!("valid short {}", is_valid_build_id("0123"));
    println!("state alpha {}", state_text(&l.state("alpha")));

    let c1 = l.next_caller();
    emit(l.request(c1, "alpha", 10.0));
    let c2 = l.next_caller();
    emit(l.request(c2, "alpha", 11.0));
    println!("state alpha {}", state_text(&l.state("alpha")));
    emit(l.complete("alpha", Attempt(1), MAIN));
    println!("state alpha {}", state_text(&l.state("alpha")));
    println!("is_loaded alpha {}", l.is_loaded("alpha"));

    let c3 = l.next_caller();
    emit(l.request(c3, "beta", 20.0));
    emit(l.fail("beta", Attempt(2), SplitError::Fetch(404)));
    println!("state beta {}", state_text(&l.state("beta")));

    let c4 = l.next_caller();
    emit(l.request(c4, "beta", 30.0));
    println!("next_deadline {}", deadline_text(l.next_deadline()));
    emit(l.tick(44.0));
    emit(l.tick(45.0));

    emit(l.prefetch("gamma", 50.0));
    println!("in_flight {}", l.in_flight_count());
    emit(l.complete("gamma", Attempt(4), BAD));
    println!("stale {}", stale_build());

    let fires = Arc::new(AtomicUsize::new(0));
    let counter = fires.clone();
    let waker: Waker = Arc::new(move || {
        counter.fetch_add(1, Ordering::SeqCst);
    });
    set_stale_build_waker(waker);
    println!("waker fires {}", fires.load(Ordering::SeqCst));

    let c5 = l.next_caller();
    emit(l.request(c5, "delta", 60.0));
    emit(l.complete("delta", Attempt(5), "0123"));
    println!("waker fires {}", fires.load(Ordering::SeqCst));

    for (expected, found) in [(Some(MAIN), Some(MAIN)), (Some(MAIN), Some(BAD)), (None, Some(MAIN)), (None, Some("bad"))] {
        match validate_chunk_build_id(expected, found) {
            Ok(id) => println!("validate ok {}", id),
            Err(err) => println!("validate err {:?}", err),
        }
    }

    println!("loaded_count {}", l.loaded_count());
    println!("in_flight {}", l.in_flight_count());
    println!("next_deadline {}", deadline_text(l.next_deadline()));
    println!("state gamma {}", state_text(&l.state("gamma")));
    println!("state delta {}", state_text(&l.state("delta")));
}

fn main() {
    let cases: Vec<SplitError> = vec![
        SplitError::Fetch(0),
        SplitError::Fetch(404),
        SplitError::Fetch(500),
        SplitError::Compile,
        SplitError::stale("build-1", "build-2"),
        SplitError::stale("", "x"),
        SplitError::Timeout,
    ];
    for c in &cases {
        println!("display {:?} = {}", c, c);
        println!("debug {:?}", c);
        println!("retryable {:?} = {}", c, c.is_retryable());
    }
    println!("eq stale same = {}", SplitError::stale("a", "b") == SplitError::stale("a", "b"));
    println!("eq stale diff = {}", SplitError::stale("a", "b") == SplitError::stale("a", "c"));
    println!("eq fetch diff = {}", SplitError::Fetch(1) == SplitError::Fetch(2));
    println!("eq compile diff = {}", SplitError::Compile == SplitError::Timeout);
    let v: Box<dyn std::error::Error> = Box::new(SplitError::Timeout);
    println!("error source = {}", v);
    trace_loader();
}
