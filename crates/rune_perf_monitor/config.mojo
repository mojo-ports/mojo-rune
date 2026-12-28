# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/config.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validated configuration for WindowMonitor.

Deviations: Rust `Duration` fields are `Int` nanoseconds (`work_budget_ns`, `peak_hold_ns`);
`minimum_samples` (u16) is `Int`; `validate()` returns `Optional[ConfigError]` (None means valid)
instead of `Result<(), ConfigError>`. `Duration::is_zero` is tested as `<= 0` because `Int` can be
negative. `std::error::Error` and `Display` become `ConfigError.message()`.
"""
from std.math import isfinite

comptime MAX_MINIMUM_SAMPLES: Int = 1_000
comptime DEFAULT_EXPORT_CAPACITY: Int = 2_000
comptime DEFAULT_QUIET_ATTEMPT_THRESHOLD_US: Int = 500


enum ConfigError(Copyable, ImplicitlyCopyable, Equatable):
    """Invalid MonitorConfig parameter."""

    case ZeroWorkBudget
    case InvalidMinimumSamples
    case InvalidRateThreshold

    def message(self) -> String:
        """Same text as the Rust `Display` impl."""
        match self:
            case ConfigError.ZeroWorkBudget:
                return "work_budget must be greater than zero"
            case ConfigError.InvalidMinimumSamples:
                return "minimum_samples must be within 1..=1000"
            case ConfigError.InvalidRateThreshold:
                return "rate thresholds must be finite and non-negative"


struct MonitorConfig(Copyable, ImplicitlyCopyable):
    """Configuration for one WindowMonitor."""

    var work_budget_ns: Int
    var minimum_samples: Int
    var unchanged_hz_threshold: Float64
    var quiet_drawn_hz: Float64
    var peak_hold_ns: Int
    var export_capacity: Int
    var quiet_attempt_threshold_us: Int

    def __init__(out self):
        """`MonitorConfig::default()`."""
        self.work_budget_ns = 5_000_000
        self.minimum_samples = 200
        self.unchanged_hz_threshold = 10.0
        self.quiet_drawn_hz = 1.0
        self.peak_hold_ns = 1_500_000_000
        self.export_capacity = DEFAULT_EXPORT_CAPACITY
        self.quiet_attempt_threshold_us = DEFAULT_QUIET_ATTEMPT_THRESHOLD_US

    def __init__(
        out self,
        work_budget_ns: Int,
        minimum_samples: Int,
        unchanged_hz_threshold: Float64,
        quiet_drawn_hz: Float64,
        peak_hold_ns: Int,
        export_capacity: Int,
        quiet_attempt_threshold_us: Int,
    ):
        self.work_budget_ns = work_budget_ns
        self.minimum_samples = minimum_samples
        self.unchanged_hz_threshold = unchanged_hz_threshold
        self.quiet_drawn_hz = quiet_drawn_hz
        self.peak_hold_ns = peak_hold_ns
        self.export_capacity = export_capacity
        self.quiet_attempt_threshold_us = quiet_attempt_threshold_us

    def validate(self) -> Optional[ConfigError]:
        """`MonitorConfig::validate` (crate-private in Rust). None when valid."""
        if self.work_budget_ns <= 0:
            return Optional[ConfigError](ConfigError.ZeroWorkBudget)
        if self.minimum_samples == 0 or self.minimum_samples > MAX_MINIMUM_SAMPLES:
            return Optional[ConfigError](ConfigError.InvalidMinimumSamples)
        if (
            not isfinite(self.unchanged_hz_threshold)
            or self.unchanged_hz_threshold < 0.0
            or not isfinite(self.quiet_drawn_hz)
            or self.quiet_drawn_hz < 0.0
        ):
            return Optional[ConfigError](ConfigError.InvalidRateThreshold)
        return Optional[ConfigError]()
