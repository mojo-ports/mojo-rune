# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/layer_pools_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layer-pool export tests (4 upstream). All 4 are DEFERRED (marker for part 149.4): each needs the residency export
(export.rs, export_ring.rs, json_fmt.rs, monitor.rs; not ported) and the rune crate's
rune::render::residency types, neither in the Mojo tree.
"""


def main():
    print("DEFERRED layer_pools_none_keeps_residency_export_byte_identical: blocked: export.rs, json_fmt.rs, WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED layer_pools_zero_writes_measured_empty_object: blocked: export.rs, json_fmt.rs, WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED layer_pools_nonzero_classes_write_every_counter_in_slot_order: blocked: export.rs, json_fmt.rs, WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("DEFERRED layer_pools_without_residency_writes_nothing: blocked: export.rs, json_fmt.rs, WindowMonitor (monitor.rs) not in tree; marker for part 149.4")
    print("deferred 4 of 4 layer_pools tests")
