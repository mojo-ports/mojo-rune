# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/mdct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis inverse MDCT (f64 FFT core), power-complementary window slopes, window application and
overlap-add with output sanitization.

Deviations from upstream `vorbis/mdct.rs`:
- `Imdct::transform` takes the input and output as `List`s with offsets (Rust takes sub-slices).
- Lists replace `Vec`; `reserve_exact` is not modelled.
- `sin_cos_f64` is the same polynomial in f64, so trig values and window slopes are bit-identical.
"""

from rune_audio.vorbis.shared_types_153_22 import (
    FRAC_PI_2,
    TAU,
    Imdct,
    apply_window,
    build_window_slope,
    imdct_new,
    imdct_transform,
    overlap_add_and_save,
    sanitize,
    sin_cos_f64,
    window_slope_sample,
)
