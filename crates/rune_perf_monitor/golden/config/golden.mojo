# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/config.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the defaults and validation verdicts, same text as golden_rust.rs."""
from rune_perf_monitor.config import MonitorConfig, ConfigError


def verdict(e: Optional[ConfigError]) -> String:
    if e:
        return e.value().message()
    return "ok"


def main():
    var d = MonitorConfig()
    print("work_budget_ns=" + String(d.work_budget_ns))
    print("minimum_samples=" + String(d.minimum_samples))
    print("unchanged_hz_threshold=" + String(d.unchanged_hz_threshold))
    print("quiet_drawn_hz=" + String(d.quiet_drawn_hz))
    print("peak_hold_ns=" + String(d.peak_hold_ns))
    print("export_capacity=" + String(d.export_capacity))
    print("quiet_attempt_threshold_us=" + String(d.quiet_attempt_threshold_us))
    print("default=" + verdict(d.validate()))

    var c = MonitorConfig()
    c.work_budget_ns = 0
    print("zero_budget=" + verdict(c.validate()))
    c = MonitorConfig()
    c.minimum_samples = 0
    print("min_0=" + verdict(c.validate()))
    c.minimum_samples = 1
    print("min_1=" + verdict(c.validate()))
    c.minimum_samples = 1000
    print("min_1000=" + verdict(c.validate()))
    c.minimum_samples = 1001
    print("min_1001=" + verdict(c.validate()))
    c = MonitorConfig()
    c.unchanged_hz_threshold = 0.0
    print("unchanged_0=" + verdict(c.validate()))
    c.unchanged_hz_threshold = -0.5
    print("unchanged_neg=" + verdict(c.validate()))
    c = MonitorConfig()
    c.quiet_drawn_hz = 1e308 * 10.0
    print("quiet_inf=" + verdict(c.validate()))
    c = MonitorConfig()
    c.quiet_drawn_hz = 0.0 / 0.0
    print("quiet_nan=" + verdict(c.validate()))
    c = MonitorConfig()
    c.quiet_drawn_hz = 2.5
    c.work_budget_ns = 1
    print("tight=" + verdict(c.validate()))
