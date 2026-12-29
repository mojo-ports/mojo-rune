// Golden printer: compiles the upstream config.rs unchanged and prints the lib-level re-exported
// constants and error messages. The rest of lib.rs needs the rune crate, so only config is included.
// Build: rustc --edition 2024 -o <scratch>/golden_lib_rust crates/rune_perf_monitor/golden/lib/golden_rust.rs
#[path = "../../../../upstream/src/crates/rune-perf-monitor/src/config.rs"]
#[allow(dead_code)]
mod config;

pub use config::{ConfigError, DEFAULT_EXPORT_CAPACITY, DEFAULT_QUIET_ATTEMPT_THRESHOLD_US, MonitorConfig};

fn main() {
    println!("export_capacity={}", DEFAULT_EXPORT_CAPACITY);
    println!("quiet_attempt_threshold_us={}", DEFAULT_QUIET_ATTEMPT_THRESHOLD_US);
    println!("err_zero_budget={}", ConfigError::ZeroWorkBudget);
    println!("err_min_samples={}", ConfigError::InvalidMinimumSamples);
    println!("err_rate={}", ConfigError::InvalidRateThreshold);
    let d = MonitorConfig::default();
    println!("default_export_capacity={}", d.export_capacity);
}
