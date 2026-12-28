# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Opus decoder: SILK and CELT layers, packet framing, and the RFC 7845 decoder front end.

Submodules: `range` (range decoder), `toc` (packet TOC and framing), `silk/`, `celt/`, `decoder`.
Decoder output is always 48 kHz, matching the Ogg Opus and Opus-in-MP4 containers.
"""

comptime SAMPLE_RATE_HZ: Int = 48000
