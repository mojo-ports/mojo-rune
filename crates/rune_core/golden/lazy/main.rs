#![allow(dead_code, unused_imports)]

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

pub type Waker = Arc<dyn Fn() + Send + Sync>;

pub mod sync {
    use super::{Mutex, MutexGuard, PoisonError};

    pub fn lock_unpoisoned<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
        mutex.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

#[path = "machine.rs"]
mod machine;
#[path = "lazy.rs"]
mod lazy;

use lazy::{Attempt, LazyEffect, LazyError, LazyOptions, LazySlot, LazyState, LazyStep};

fn effect_text(step: &LazyStep) -> String {
    let mut out = Vec::new();
    step.for_each_effect(|effect| match effect {
        LazyEffect::StartLoad(attempt) => out.push(format!("S{}", attempt.0)),
        LazyEffect::WakeAt(due) => out.push(format!("W{}", (due * 1000.0) as i64)),
        LazyEffect::CancelWake => out.push("C".to_owned()),
    });
    if out.is_empty() { "-".to_owned() } else { out.join(",") }
}

fn state_text(slot: &LazySlot<i32, &'static str>) -> String {
    match slot.state() {
        LazyState::Idle => "idle".to_owned(),
        LazyState::Loading => "loading".to_owned(),
        LazyState::Ready(value) => format!("ready:{value}"),
        LazyState::Failed(LazyError::TimedOut) => "failed:timeout".to_owned(),
        LazyState::Failed(LazyError::Load(error)) => format!("failed:{error}"),
    }
}

fn attempt_text(attempt: Option<Attempt>) -> u64 {
    attempt.map_or(0, |a| a.0)
}

fn wake_text(wake: Option<f64>) -> i64 {
    wake.map_or(0, |due| (due * 1000.0) as i64)
}

fn emit_step(label: &str, step: &LazyStep) {
    println!("step {label} changed={} effects={}", u8::from(step.changed), effect_text(step));
}

fn emit_slot(label: &str, slot: &LazySlot<i32, &'static str>, wakes: &AtomicUsize) {
    println!(
        "slot {label} state={} active={} settled={} wake={} retries={} wakes={}",
        state_text(slot),
        attempt_text(slot.active_attempt()),
        attempt_text(slot.settled_attempt()),
        wake_text(slot.next_wake_at()),
        slot.retries_used(),
        wakes.load(Ordering::Relaxed),
    );
}

fn main() {
    let wakes = Arc::new(AtomicUsize::new(0));
    let counter = Arc::clone(&wakes);
    let waker: Waker = Arc::new(move || { counter.fetch_add(1, Ordering::Relaxed); });
    let options = LazyOptions::new().with_deadline(Some(Duration::from_secs(5)));
    let mut slot = LazySlot::<i32, &'static str>::with_waker(options, waker);

    let start = slot.load(1.0);
    let first = start.started_attempt().expect("initial load attempt");
    emit_step("start", &start);
    emit_slot("started", &slot, &wakes);
    let mid = slot.poll(5.99);
    emit_step("before-deadline", &mid);
    let resolved = slot.resolve(first, 42);
    emit_step("resolve", &resolved);
    emit_slot("ready", &slot, &wakes);
    let duplicate = slot.resolve(first, 99);
    emit_step("duplicate", &duplicate);
    emit_slot("duplicate-ignored", &slot, &wakes);

    let options = LazyOptions::new()
        .with_deadline(None)
        .with_max_retries(2)
        .with_backoff(Duration::from_secs(1), Duration::from_secs(4));
    let retry_wakes = Arc::new(AtomicUsize::new(0));
    let retry_counter = Arc::clone(&retry_wakes);
    let retry_waker: Waker = Arc::new(move || { retry_counter.fetch_add(1, Ordering::Relaxed); });
    let mut retrying = LazySlot::<i32, &'static str>::with_waker(options, retry_waker);
    let initial = retrying.load(0.0);
    let a1 = initial.started_attempt().expect("retry attempt 1");
    emit_step("retry-start", &initial);
    let failed1 = retrying.fail(a1, "offline", 2.0);
    emit_step("fail-1", &failed1);
    emit_slot("backoff-1", &retrying, &retry_wakes);
    let retry1 = retrying.poll(3.0);
    let a2 = retry1.started_attempt().expect("retry attempt 2");
    emit_step("retry-2", &retry1);
    let failed2 = retrying.fail(a2, "offline", 3.0);
    emit_step("fail-2", &failed2);
    emit_slot("backoff-2", &retrying, &retry_wakes);
    let retry2 = retrying.poll(5.0);
    let a3 = retry2.started_attempt().expect("retry attempt 3");
    emit_step("retry-3", &retry2);
    let failed3 = retrying.fail(a3, "offline", 5.0);
    emit_step("fail-final", &failed3);
    emit_slot("failed", &retrying, &retry_wakes);

    let mut stale = LazySlot::<i32, &'static str>::new(LazyOptions::new());
    let started = stale.load(0.0);
    let stale_attempt = started.started_attempt().expect("stale attempt");
    let reloaded = stale.reload(1.0);
    let current = reloaded.started_attempt().expect("reloaded attempt");
    emit_step("reload", &reloaded);
    let ignored = stale.resolve(stale_attempt, 7);
    emit_step("stale-reply", &ignored);
    let reset = stale.reset();
    emit_step("reset", &reset);
    emit_slot("reset-idle", &stale, &wakes);
    println!("tokens stale={} current={}", stale_attempt.0, current.0);
}
