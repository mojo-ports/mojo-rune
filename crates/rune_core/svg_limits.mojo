# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Admission budgets for restricted plain-geometry SVG icons."""


@fieldwise_init
struct SvgLimits(Copyable, ImplicitlyCopyable, Equatable):
    var max_svg_bytes: UInt
    var max_output_bytes: UInt
    var max_depth: UInt
    var max_elements: UInt
    var max_shapes: UInt
    var max_layers: UInt
    var max_animations: UInt
    var max_attrs_per_tag: UInt
    var max_path_bytes: UInt
    var max_path_commands: UInt
    var max_points_numbers: UInt
    var max_keyframes: UInt
    var max_dash_entries: UInt
    var min_dash_sum: Float32
    var max_transform_ops: UInt
    var min_view_dim: Float32
    var max_view_dim: Float32
    var min_dur_secs: Float32
    var max_clock_secs: Float32
    var max_repeat_count: Float32
    var max_coord: Float32
    var max_stroke_width: Float32
    var max_scale: Float32
    var max_skew_deg: Float32
    var min_spline_y: Float32
    var max_spline_y: Float32

    comptime MAX_SVG_BYTES: UInt = 32 * 1024
    comptime MAX_OUTPUT_BYTES: UInt = 64 * 1024
    comptime MAX_DEPTH: UInt = 16
    comptime MAX_ELEMENTS: UInt = 128
    comptime MAX_SHAPES: UInt = 64
    comptime MAX_LAYERS: UInt = 8
    comptime MAX_ANIMATIONS: UInt = 16
    comptime MAX_ATTRS_PER_TAG: UInt = 32
    comptime MAX_PATH_BYTES: UInt = 16 * 1024
    comptime MAX_PATH_COMMANDS: UInt = 1024
    comptime MAX_POINTS_NUMBERS: UInt = 1024
    comptime MAX_KEYFRAMES: UInt = 64
    comptime MAX_DASH_ENTRIES: UInt = 32
    comptime MIN_DASH_SUM: Float32 = 0.5
    comptime MAX_TRANSFORM_OPS: UInt = 8
    comptime MIN_VIEW_DIM: Float32 = 1.0
    comptime MAX_VIEW_DIM: Float32 = 4096.0
    comptime MIN_DUR_SECS: Float32 = 0.016
    comptime MAX_CLOCK_SECS: Float32 = 3600.0
    comptime MAX_REPEAT_COUNT: Float32 = 10_000.0
    comptime MAX_COORD: Float32 = 4096.0
    comptime MAX_STROKE_WIDTH: Float32 = 256.0
    comptime MAX_SCALE: Float32 = 64.0
    comptime MAX_SKEW_DEG: Float32 = 85.0
    comptime MIN_SPLINE_Y: Float32 = -4.0
    comptime MAX_SPLINE_Y: Float32 = 5.0

    @staticmethod
    def default() -> SvgLimits:
        return SvgLimits(
            32 * 1024, 64 * 1024, 16, 128, 64, 8, 16, 32,
            16 * 1024, 1024, 1024, 64, 32, 0.5, 8,
            1.0, 4096.0, 0.016, 3600.0, 10_000.0, 4096.0,
            256.0, 64.0, 85.0, -4.0, 5.0,
        )
