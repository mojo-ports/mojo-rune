// Golden reference: prints diagnostic dispatch results for the Mojo port to match.
// Timestamps are not printed (Mojo and Rust clocks differ); time and sync are stubbed.
#![allow(dead_code)]

#[path = "../../../../upstream/src/crates/rune-core/src/diagnostic.rs"]
mod diagnostic;

mod sync {
    pub fn lock_unpoisoned<T: ?Sized>(m: &std::sync::Mutex<T>) -> std::sync::MutexGuard<'_, T> {
        m.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }
}

mod time {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct Instant;

    pub fn now() -> Instant {
        Instant
    }
}

mod tls {
    macro_rules! thread_local_shim {
        ($($t:tt)*) => { ::std::thread_local! { $($t)* } };
    }
    pub(crate) use thread_local_shim as thread_local;
}

use std::sync::{Arc, Mutex};

use diagnostic::*;

type Log = Arc<Mutex<Vec<String>>>;

fn fmt(d: &Diagnostic) -> String {
    format!(
        "{}|{}|{}|{}|{}",
        d.severity().as_str(),
        d.subsystem().as_str(),
        d.code().as_str(),
        d.window().unwrap_or("-"),
        d.message()
    )
}

fn tap(log: &Log) -> DiagnosticGuard {
    let sink = Arc::clone(log);
    tap_diagnostics(move |d: &Diagnostic| sink.lock().unwrap().push(fmt(d)))
}

fn dump(name: &str, log: &Log) {
    for line in log.lock().unwrap().iter() {
        println!("{name} {line}");
    }
}

fn main() {
    println!("consts {} {}", MAX_DIAGNOSTIC_MESSAGE_BYTES, MAX_DISTINCT_PER_CODE);
    println!(
        "sev {} {} {}",
        DiagnosticSeverity::Degraded.as_str(),
        DiagnosticSeverity::Error.as_str(),
        DiagnosticSeverity::Fatal.as_str()
    );
    println!(
        "code {} {} {}",
        DiagnosticCode::GpuDeviceLost.as_str(),
        DiagnosticCode::DiagnosticsMuted.as_str(),
        DiagnosticCode::GpuDeviceLost.subsystem().map_or("-", |s| s.as_str())
    );
    println!(
        "truncate [{}] [{}]",
        truncate_message("  hello world  ", "fallback"),
        truncate_message("   \n\t  ", "fallback")
    );
    let long = "x".repeat(MAX_DIAGNOSTIC_MESSAGE_BYTES + 100);
    let t = truncate_message(&long, "fallback");
    println!("long {} {}", t.len(), t.ends_with("..."));
    let mut multi = "b".repeat(MAX_DIAGNOSTIC_MESSAGE_BYTES - 5);
    multi.push_str("\u{1F980}\u{1F980}");
    let tm = truncate_message(&multi, "fallback");
    println!("multi {} {}", tm.len(), tm.ends_with("..."));

    // Tap A: isolated, dropped early.
    let la: Log = Arc::new(Mutex::new(Vec::new()));
    let lb: Log = Arc::new(Mutex::new(Vec::new()));
    let lc: Log = Arc::new(Mutex::new(Vec::new()));
    let ga = tap(&la);
    let gb = tap(&lb);
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Degraded, DiagnosticCode::GpuAdapterFallback, Some("main"), "shared-event-1");
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Fatal, DiagnosticCode::GpuSurfaceGiveUp, Some("inspector"), "shared-event-2");
    dump("A", &la);
    drop(ga);

    // Tap C: fresh tap sees a repeat because each tap owns its dedup table.
    let gc = tap(&lc);
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Degraded, DiagnosticCode::GpuAdapterFallback, Some("main"), "shared-event-1");
    dump("C", &lc);
    drop(gc);

    // Tap B: bounded dedup, blank window, discrete device loss.
    let code = DiagnosticCode::GpuSurfaceReplaceRetry;
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, code, Some("w1"), "dup-msg");
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, code, Some("w1"), "dup-msg");
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, code, Some("w2"), "dup-msg");
    for i in 2..MAX_DISTINCT_PER_CODE {
        emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, code, Some("w1"), &format!("distinct-{i}"));
    }
    for i in 0..5 {
        emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, code, Some("w1"), &format!("overflow-{i}"));
    }
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Degraded, DiagnosticCode::GpuSoftwareFallback, Some("w1"), "switched to software");
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Degraded, DiagnosticCode::GpuDirectVulkanFallback, Some("   "), "   ");
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, DiagnosticCode::GpuUncapturedError, None, "uncaptured-keep-dedup");
    let msg = "the GPU device was lost (Unknown): DXGI_ERROR_DEVICE_REMOVED";
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, DiagnosticCode::GpuDeviceLost, None, msg);
    emit(DiagnosticSubsystem::Gpu, DiagnosticSeverity::Error, DiagnosticCode::GpuDeviceLost, None, msg);
    dump("B", &lb);
    drop(gb);
}
