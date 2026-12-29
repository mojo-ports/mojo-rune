# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# PARTIAL PORT (re-export facade). Mojo 1.3 has no `pub use`; a name imported here is visible to
# `from rune_perf_monitor.lib import X`, which is how the `pub use` lines are expressed.
#
# Ported re-exports: Activity; ConfigError, MonitorConfig, DEFAULT_EXPORT_CAPACITY,
# DEFAULT_QUIET_ATTEMPT_THRESHOLD_US; the eight *FastPathsReport structs and FastPathsReport;
# Quantile, BinRange, LatencyHistogram from rune_perf.live.
#
# Deferred (upstream module not in the Mojo tree yet): chrome_trace, export, export_ring, json_fmt,
# monitor (WindowMonitor, Capture, Control, FrameSample, ...), process, spans, stages, stats_window,
# ui (cfg feature), and every `pub use rune::*`, `pub use rune_present::*`, `pub use procwatch::*`
# re-export. Deferred re-exports: BudgetVerdict (ported as Int codes VERDICT_* in rune_perf.live),
# CacheCounts (not in rune_perf.live yet).
#
# Not ported: `#![forbid(unsafe_code)]` (Mojo has no unsafe block to forbid) and the `#[cfg(test)]`
# module list (tests live under tests/).
"""Opt-in live performance monitor primitives: facade over the ported rune-perf-monitor modules.

Importing this module starts no thread, timer, recorder or global allocator.
"""

from rune_perf_monitor.activity import Activity
from rune_perf_monitor.config import (
    ConfigError,
    DEFAULT_EXPORT_CAPACITY,
    DEFAULT_QUIET_ATTEMPT_THRESHOLD_US,
    MonitorConfig,
)
from rune_perf_monitor.fast_paths import (
    DamageFastPathsReport,
    FastPathsReport,
    PacingFastPathsReport,
    PaintKeepFastPathsReport,
    PoseFastPathsReport,
    RemountFastPathsReport,
    SpatialFastPathsReport,
    UploadFastPathsReport,
)
from rune_perf.live import BinRange, LatencyHistogram, Quantile
