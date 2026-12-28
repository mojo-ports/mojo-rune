# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/kerx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Apply one decoded kerx format-1 value to glyph positioning fields."""

@fieldwise_init
struct AatKerxF1Adjustment(Copyable, ImplicitlyCopyable):
    var attach_type: UInt8
    var attach_chain: Int32
    var x_advance: Float32
    var x_offset: Float32
    var y_offset: Float32


def aat_kerx_f1_adjustment(
    value: Int32,
    cross_stream: Bool,
    attach_type: UInt8,
    attach_chain: Int32,
    x_advance: Float32,
    x_offset: Float32,
    y_offset: Float32,
) -> AatKerxF1Adjustment:
    var result = AatKerxF1Adjustment(attach_type, attach_chain, x_advance, x_offset, y_offset)
    if cross_stream:
        if value == -32768:
            result.attach_type = 0
            result.attach_chain = 0
            result.y_offset = 0.0
        elif result.attach_type != 0:
            result.y_offset += Float32(value)
    else:
        result.x_advance += Float32(value)
        result.x_offset += Float32(value)
    return result
