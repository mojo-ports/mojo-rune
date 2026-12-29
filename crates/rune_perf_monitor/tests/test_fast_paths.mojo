# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/fast_paths_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast-path tests (7 upstream). All 7 are DEFERRED: each drives WindowMonitor (monitor.rs, not ported; marker for part 149.4)
and the rune crate (FrameObservation, FrameCacheCounts, FrameOutcome, rune::time::Instant), neither in the Mojo tree.
"""


def main():
    print("DEFERRED hidden_monitor_allocates_zero_fast_path_state_and_omits_fast_paths_identically: blocked: WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED baseline_on_first_sample_ordinary_and_cpu_intervals_and_older_consumer_compat: blocked: WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED cross_boundary_reasons_export_interval_deltas_and_detect_a_subcounter_reset: blocked: WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED explicit_freeze_trigger_freeze_clear_and_no_live_fallback_when_frozen_missing: blocked: WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED renderer_recreation_counter_reset_gate_gap_window_switch_and_two_window_isolation: blocked: WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED pacing_watchdog_phase_shift_and_signed_lead_round_trip_in_perf_json: blocked: WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED spatial_fast_path_deltas_resets_and_json_round_trip: blocked: WindowMonitor (monitor.rs) and json_fmt.rs not in tree; marker for part 149.4")
    print("deferred 7 of 7 fast_paths tests")
