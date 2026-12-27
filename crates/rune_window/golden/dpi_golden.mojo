from std.math import isnan
from std.memory import bitcast
from rune_window.dpi import LogicalPosition, LogicalSize, Size, pixel_from_f64, validate_scale_factor


def emit(value: Float64, scale: Float64) raises:
    var valid = validate_scale_factor(scale)
    var float_bits = bitcast[DType.uint32](pixel_from_f64[DType.float32](value))
    if isnan(value):
        float_bits = 0
    print(
        Int(valid),
        pixel_from_f64[DType.uint8](value),
        pixel_from_f64[DType.uint16](value),
        pixel_from_f64[DType.uint32](value),
        pixel_from_f64[DType.uint64](value),
        pixel_from_f64[DType.int8](value),
        pixel_from_f64[DType.int16](value),
        pixel_from_f64[DType.int32](value),
        pixel_from_f64[DType.int64](value),
        float_bits,
    )
    if not valid:
        return
    var logical = LogicalPosition[DType.float64](value, -value)
    var physical = logical.to_physical[DType.int32](scale)
    var back = physical.to_logical[DType.float32](scale)
    var clamped = Size.clamp(
        Size(LogicalSize[DType.float64](value, -value)),
        Size(LogicalSize[DType.float64](0.4, 1.6)),
        Size(LogicalSize[DType.float64](1e20, 2.4)),
        scale,
    ).to_physical[DType.uint32](0.0)
    print(
        physical.x, physical.y,
        bitcast[DType.uint32](back.x), bitcast[DType.uint32](back.y),
        clamped.width, clamped.height,
    )


def main() raises:
    var edges: List[UInt64] = [
        0, 1, 0x000f_ffff_ffff_ffff, 0x0010_0000_0000_0000, 0x3fdf_ffff_ffff_ffff,
        0x3fe0_0000_0000_0000, 0x3fe0_0000_0000_0001, 0x3ff0_0000_0000_0000,
        0x3ff8_0000_0000_0000, 0x4000_0000_0000_0000, 0x405f_e000_0000_0000,
        0x406f_f000_0000_0000, 0x40df_ffe0_0000_0000, 0x40ef_fff0_0000_0000,
        0x41df_ffff_ffe0_0000, 0x41ef_ffff_fff0_0000, 0x43df_ffff_ffff_ffff,
        0x43e0_0000_0000_0000, 0x43ef_ffff_ffff_ffff, 0x43f0_0000_0000_0000,
        0x7fef_ffff_ffff_ffff, 0x7ff0_0000_0000_0000, 0x7ff8_0000_0000_0000,
    ]
    for bits in edges:
        for scale_bits in edges:
            var value = bitcast[DType.float64](bits)
            var scale = bitcast[DType.float64](scale_bits)
            emit(value, scale)
            emit(-value, -scale)
            emit(-value, scale)

    var state = UInt64(0x3456_abcd_9087_1234)
    for i in range(100_000):
        state = state * 6364136223846793005 + 1
        if i % 2 == 0:
            var scale_bits = ((state << 13) | (state >> 51)) & 0x7fff_ffff_ffff_ffff
            emit(bitcast[DType.float64](state), bitcast[DType.float64](scale_bits))
        else:
            emit(Float64(state.cast[DType.int32]()) / 128.0, Float64(((state >> 32) % 512) + 1) / 128.0)
