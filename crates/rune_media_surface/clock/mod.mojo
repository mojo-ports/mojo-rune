# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/clock/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact rational time primitives (`fps_num / fps_den`), signed frame indices, and audio-clock
positions shared between native video surfaces and higher-level frame clocks.

Re-exports the public names of `clock/rational.mojo`; importers use `rune_media_surface.clock.mod`.
"""

from rune_media_surface.clock.rational import (
    AudioPosition,
    FrameIndex,
    FrameRate,
    RationalTime,
    frames_to_duration,
)
