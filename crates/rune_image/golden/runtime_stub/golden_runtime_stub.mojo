# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/runtime_stub/rust_driver for runtime_stub.rs (step 72.7).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/runtime_stub/golden_runtime_stub.mojo
Floats are printed as raw bit patterns (f32 8 hex digits, f64 16 hex digits), matching Rust
`to_bits()`. Diff the two outputs; the golden diff must be empty.
"""

from std.memory import bitcast

from rune_image.blocks import (
    astc_format,
    bc7_format,
    block_bytes,
    block_dimensions,
    block_format_is_valid,
    level_byte_len,
)
from rune_image.limits import limits_default
from rune_image.runtime_stub.mod import (
    AnimationControl,
    app_icon_rgba,
    downsample_rgba,
    mip_chain_bytes,
    probe_raster,
    probe_raster_with_format,
    raster_rgba_contain,
    raster_rgba_cover,
    scaled_dimensions,
    themed_icon_rgba,
)


def hex_of(u: UInt64, digits: Int) -> String:
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(digits):
        var shift = 4 * (digits - 1 - k)
        o += String(h[byte=Int((u >> UInt64(shift)) & UInt64(0xF))])
    return o


def b64(x: Float64) -> String:
    return hex_of(bitcast[DType.uint64](x), 16)


def b32(x: Float32) -> String:
    return hex_of(UInt64(bitcast[DType.uint32](x)), 8)


def opt(v: Int) -> String:
    if v < 0:
        return "none"
    return String(v)


def yn(b: Bool) -> String:
    return "true" if b else "false"


def main():
    var a = AnimationControl()
    print(
        "anim_default playing=" + yn(a.is_playing()) + " rate=" + b32(a.rate())
        + " looping=" + yn(a.looping()) + " time=" + b64(a.time())
        + " frame=" + String(a.current_frame())
    )
    var b = a.copy()
    a.pause()
    print("anim_shared_pause b_playing=" + yn(b.is_playing()))
    b.play()
    print("anim_play a_playing=" + yn(a.is_playing()))
    var inputs = List[Float32]()
    inputs.append(bitcast[DType.float32](UInt32(0x00000000)))
    inputs.append(bitcast[DType.float32](UInt32(0xBF800000)))
    inputs.append(bitcast[DType.float32](UInt32(0x7FC00000)))
    inputs.append(bitcast[DType.float32](UInt32(0x7F800000)))
    inputs.append(bitcast[DType.float32](UInt32(0x3A83126F)))
    inputs.append(bitcast[DType.float32](UInt32(0x3FC00000)))
    inputs.append(bitcast[DType.float32](UInt32(0x42C80000)))
    for i in range(len(inputs)):
        a.set_rate(inputs[i])
        print("anim_set_rate in=" + b32(inputs[i]) + " rate=" + b32(a.rate()))
    a.set_looping(False)
    print("anim_looping looping=" + yn(b.looping()))
    a.seek(2.0)
    a.seek_frame(5)
    print("anim_seek playing=" + yn(a.is_playing()) + " frame=" + String(a.current_frame()))
    a.step(3)
    print("anim_step playing=" + yn(b.is_playing()))

    var shapes = List[Tuple[Int, Int]]()
    shapes.append((4, 4))
    shapes.append((5, 4))
    shapes.append((5, 5))
    shapes.append((6, 5))
    shapes.append((6, 6))
    shapes.append((8, 5))
    shapes.append((8, 6))
    shapes.append((8, 8))
    shapes.append((10, 5))
    shapes.append((10, 6))
    shapes.append((10, 8))
    shapes.append((10, 10))
    shapes.append((12, 10))
    shapes.append((12, 12))
    shapes.append((3, 3))
    shapes.append((13, 13))
    shapes.append((0, 4))
    shapes.append((4, 0))
    for i in range(len(shapes)):
        var w = shapes[i][0]
        var h = shapes[i][1]
        var f = astc_format(w, h)
        var d = block_dimensions(f)
        print(
            "astc " + String(w) + " " + String(h) + " valid=" + yn(block_format_is_valid(f))
            + " dims=" + String(d[0]) + " " + String(d[1]) + " astc=true bc7=false"
            + " bytes=" + String(block_bytes(f)) + " lvl=" + opt(level_byte_len(f, 17, 9))
        )
    var c = bc7_format()
    var cd = block_dimensions(c)
    print(
        "bc7 valid=" + yn(block_format_is_valid(c)) + " dims=" + String(cd[0]) + " " + String(cd[1])
        + " astc=false bc7=true bytes=" + String(block_bytes(c))
        + " lvl_1x1=" + opt(level_byte_len(c, 1, 1))
        + " lvl_17x9=" + opt(level_byte_len(c, 17, 9))
        + " lvl_0x5=" + opt(level_byte_len(c, 0, 5))
    )
    print("astc_bad_lvl=" + opt(level_byte_len(astc_format(13, 13), 17, 9)))

    var mips = List[Tuple[Int, Int]]()
    mips.append((0, 5))
    mips.append((1, 1))
    mips.append((2, 2))
    mips.append((5, 3))
    mips.append((4, 4))
    mips.append((100000, 3))
    mips.append((70000, 70000))
    for i in range(len(mips)):
        print(
            "mip_chain " + String(mips[i][0]) + " " + String(mips[i][1]) + " = "
            + String(mip_chain_bytes(mips[i][0], mips[i][1]))
        )
    var sc = List[Tuple[Int, Int, Int]]()
    sc.append((100, 50, 40))
    sc.append((50, 100, 40))
    sc.append((10, 10, 0))
    sc.append((10, 10, 20))
    sc.append((3, 1, 2))
    sc.append((1, 7, 3))
    sc.append((8192, 4096, 1024))
    sc.append((7, 7, 7))
    for i in range(len(sc)):
        var r = scaled_dimensions(sc[i][0], sc[i][1], sc[i][2])
        print(
            "scaled " + String(sc[i][0]) + " " + String(sc[i][1]) + " " + String(sc[i][2])
            + " = " + String(r[0]) + " " + String(r[1])
        )

    var zero4 = List[UInt8](length=4, fill=UInt8(0))
    var limits = limits_default()
    try:
        _ = downsample_rgba(1, 1, zero4, 1, 1)
        print("downsample ok")
    except e:
        print("downsample err " + String(e))
    try:
        _ = raster_rgba_contain(zero4, 10, 10, limits)
        print("contain ok")
    except e:
        print("contain err " + String(e))
    try:
        _ = raster_rgba_cover(zero4, 10, limits)
        print("cover ok")
    except e:
        print("cover err " + String(e))
    try:
        _ = probe_raster(zero4, limits)
        print("probe ok")
    except e:
        print("probe err " + String(e))
    try:
        _ = probe_raster_with_format(zero4, limits)
        print("probe_fmt ok")
    except e:
        print("probe_fmt err " + String(e))
    var names = List[String]()
    names.append("a")
    try:
        _ = themed_icon_rgba(names, None, 16, 1)
        print("themed ok")
    except e:
        print("themed err " + String(e))
    try:
        _ = app_icon_rgba("/x", 16)
        print("app_icon ok")
    except e:
        print("app_icon err " + String(e))
