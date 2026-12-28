// Golden printer: compiles the upstream config.rs unchanged and prints the same text as golden.mojo.
// Build: rustc --edition 2024 -o <scratch>/golden_rust crates/rune_perf_monitor/golden/config/golden_rust.rs
#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/config.rs"]
#[allow(dead_code)]
mod config;

use config::{ConfigError, MonitorConfig};
use std::time::Duration;

fn verdict(r: Result<(), ConfigError>) -> String {
    match r {
        Ok(()) => "ok".to_string(),
        Err(e) => e.to_string(),
    }
}

fn main() {
    let d = MonitorConfig::default();
    println!("work_budget_ns={}", d.work_budget.as_nanos());
    println!("minimum_samples={}", d.minimum_samples);
    println!("unchanged_hz_threshold={:?}", d.unchanged_hz_threshold);
    println!("quiet_drawn_hz={:?}", d.quiet_drawn_hz);
    println!("peak_hold_ns={}", d.peak_hold.as_nanos());
    println!("export_capacity={}", d.export_capacity);
    println!("quiet_attempt_threshold_us={}", d.quiet_attempt_threshold_us);
    println!("default={}", verdict(d.validate()));

    let mut c = MonitorConfig::default();
    c.work_budget = Duration::ZERO;
    println!("zero_budget={}", verdict(c.validate()));
    c = MonitorConfig::default();
    c.minimum_samples = 0;
    println!("min_0={}", verdict(c.validate()));
    c.minimum_samples = 1;
    println!("min_1={}", verdict(c.validate()));
    c.minimum_samples = 1000;
    println!("min_1000={}", verdict(c.validate()));
    c.minimum_samples = 1001;
    println!("min_1001={}", verdict(c.validate()));
    c = MonitorConfig::default();
    c.unchanged_hz_threshold = 0.0;
    println!("unchanged_0={}", verdict(c.validate()));
    c.unchanged_hz_threshold = -0.5;
    println!("unchanged_neg={}", verdict(c.validate()));
    c = MonitorConfig::default();
    c.quiet_drawn_hz = f64::INFINITY;
    println!("quiet_inf={}", verdict(c.validate()));
    c = MonitorConfig::default();
    c.quiet_drawn_hz = f64::NAN;
    println!("quiet_nan={}", verdict(c.validate()));
    c = MonitorConfig::default();
    c.quiet_drawn_hz = 2.5;
    c.work_budget = Duration::from_nanos(1);
    println!("tight={}", verdict(c.validate()));
}
