# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/adam7.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adam7 7-pass interlacing scatter helpers (geometry lives in `codecs_png_types`)."""

from rune_codecs.codecs_png_filter import Ptr
from rune_codecs.codecs_png_types import (
    BitDepth,
    ColorType,
    pass_x_start,
    pass_x_step,
    pass_y_start,
    pass_y_step,
)


def scatter_row_bytes(
    pass_: Int,
    pass_y: Int,
    pass_width: Int,
    full_width: Int,
    bytes_per_pixel: Int,
    src_row: Ptr,
    dst: Ptr,
):
    """Scatters one expanded byte-aligned row from Adam7 `pass_` row `pass_y` into `dst`."""
    var x0 = pass_x_start(pass_)
    var dx = pass_x_step(pass_)
    var y = pass_y_start(pass_) + pass_y * pass_y_step(pass_)
    var row_base = y * full_width
    var pw = pass_width
    if pw == 0:
        return
    if dx == 1 and x0 == 0:
        var row_len = pw * bytes_per_pixel
        var d0 = row_base * bytes_per_pixel
        var i = 0
        while i + 32 <= row_len:
            dst.unsafe_store(d0 + i, src_row.unsafe_load[width=32](i))
            i += 32
        while i < row_len:
            dst[unsafe_offset=d0 + i] = src_row[unsafe_offset=i]
            i += 1
        return
    if bytes_per_pixel == 4:
        for px in range(pw):
            var d = (row_base + x0 + px * dx) * 4
            dst.unsafe_store(d, src_row.unsafe_load[width=4](px * 4))
    else:
        for px in range(pw):
            var d = (row_base + x0 + px * dx) * bytes_per_pixel
            var s = px * bytes_per_pixel
            for k in range(bytes_per_pixel):
                dst[unsafe_offset=d + k] = src_row[unsafe_offset=s + k]


def scatter_row_native(
    pass_: Int,
    pass_y: Int,
    pass_width: Int,
    full_width: Int,
    full_row_bytes: Int,
    color_type: ColorType,
    bit_depth: BitDepth,
    src_row: Ptr,
    dst: Ptr,
):
    """Scatters one unfiltered native row (including packed sub-byte samples) into zeroed `dst`."""
    var bits = bit_depth.bits()
    if bits >= 8:
        var bpp = color_type.channels() * (bits // 8)
        scatter_row_bytes(pass_, pass_y, pass_width, full_width, bpp, src_row, dst)
        return
    var x0 = pass_x_start(pass_)
    var dx = pass_x_step(pass_)
    var y = pass_y_start(pass_) + pass_y * pass_y_step(pass_)
    var row_off = y * full_row_bytes
    var pw = pass_width
    if dx == 1 and x0 == 0:
        var ppb = 8 // bits
        var full_bytes = pw // ppb
        for i in range(full_bytes):
            dst[unsafe_offset=row_off + i] = src_row[unsafe_offset=i]
        var rem_bits = (pw % ppb) * bits
        if rem_bits > 0:
            var mask = UInt8((0xFF << (8 - rem_bits)) & 0xFF)
            dst[unsafe_offset=row_off + full_bytes] = (
                dst[unsafe_offset=row_off + full_bytes] & ~mask
            ) | (src_row[unsafe_offset=full_bytes] & mask)
        return
    var per_byte = 8 // bits
    var vmask = UInt8((1 << bits) - 1)
    for px in range(pw):
        var sbit = (px % per_byte) * bits
        var v = (src_row[unsafe_offset=px // per_byte] >> UInt8(8 - bits - sbit)) & vmask
        var x = x0 + px * dx
        var dbit = (x % per_byte) * bits
        dst[unsafe_offset=row_off + x // per_byte] = dst[unsafe_offset=row_off + x // per_byte] | (
            v << UInt8(8 - bits - dbit)
        )
