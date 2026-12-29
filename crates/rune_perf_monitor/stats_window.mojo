# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/stats_window.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# FACADE (step 149.17, StatsWindow part, 2026-12-28). `Ring`, `StatsWindowSlot` and `StatsWindow`
# and every method of the Rust file (new, len, push, reserve_full, add_slot, sub_slot,
# mean_alloc_bytes, input_to_frame_p95, mean_stages, dominant_breach_stage, add_latest_stage, clear)
# were already ported with the shared types of step 149.14 (shared_types_149_14.mojo), so this file
# does not define them again. It re-exports them under the upstream module path.
#
# Deviations inherited from shared_types_149_14.mojo: Ring::push and StatsWindow::push return False
# for `grew`; retained_bytes and the Vec-capacity reserve are not ported (Mojo lists expose no
# capacity); u128 sums are Int.
"""Fixed-capacity circular buffer and rolling 1,000-frame stage/cache stats window (re-exports)."""

from rune_perf_monitor.shared_types_149_14 import Ring, StatsWindow, StatsWindowSlot
