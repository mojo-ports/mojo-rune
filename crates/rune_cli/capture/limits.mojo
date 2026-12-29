# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/capture/mod.rs (wire limits)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Wire version and hard element caps of `.runecap` v1, in a module without imports.

Split out of capture/mod.mojo so that capture/sections.mojo and capture/parse.mojo can share the
caps without importing mod.mojo (mod.mojo imports parse.mojo for `decode_bytes`): the same cycle
break as capture/flags.mojo for the header flags.
"""

comptime RUNECAP_VERSION: UInt16 = 1
"""Supported `.runecap` format version (`rune::rewind::capture::RUNECAP_VERSION`)."""

comptime MAX_CAPTURE_FRAMES: UInt32 = 16_384
comptime MAX_CAPTURE_ELEMENTS: UInt32 = 32_768
comptime MAX_SEMANTIC_NODES: UInt32 = 32_768
comptime MAX_SEMANTIC_DELTAS: UInt32 = 256
comptime MAX_FRAME_INTERVALS: Int = 1_024
comptime MAX_PERF_OBSERVATIONS: Int = 256
comptime MAX_OBSERVED_EVENTS: Int = 512
comptime MAX_UNSUPPORTED_FEATURES: Int = 128
