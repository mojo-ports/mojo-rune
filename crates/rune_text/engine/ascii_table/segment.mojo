# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/ascii_table/segment.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Minimal subset of ascii_table/segment: dirty-span limits only (rest belongs to step 43)."""

comptime INLINE_DIRTY_SPANS: Int = 8
comptime MAX_DIRTY_SPANS: Int = 512
comptime MAX_CLOSED_SPAN_LEN: Int = 16
