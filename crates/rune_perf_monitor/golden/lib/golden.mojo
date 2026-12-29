# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_rust.rs, through the lib facade."""
from rune_perf_monitor.lib import ConfigError, DEFAULT_EXPORT_CAPACITY, DEFAULT_QUIET_ATTEMPT_THRESHOLD_US, MonitorConfig


def main():
    print("export_capacity=" + String(DEFAULT_EXPORT_CAPACITY))
    print("quiet_attempt_threshold_us=" + String(DEFAULT_QUIET_ATTEMPT_THRESHOLD_US))
    print("err_zero_budget=" + ConfigError.ZeroWorkBudget.message())
    print("err_min_samples=" + ConfigError.InvalidMinimumSamples.message())
    print("err_rate=" + ConfigError.InvalidRateThreshold.message())
    var d = MonitorConfig()
    print("default_export_capacity=" + String(d.export_capacity))
