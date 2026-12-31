# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/readback.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A decoded image's pixels read back as straight RGBA (clipboard, save, mip readback).

Deviation: Rust `CopyPixels` borrows or owns bytes (`Cow`); here it always owns a copy.
The intrinsic-size downsample uses `downsample_premul_to_srgb` (part 72.4 area resampler). Rust's
`.ok()?` maps an error to None, so the Mojo side does the same. Animation frames (`motion`) are
step 79; a still `Decoded` has none, so `frame_rgba(index > 0)` returns None as Rust does.
"""

from std.math import isfinite
from rune_image.lib import ColorGamut
from rune_image.decoded import Decoded, Mip
from rune_image.mips.convert import straight_rgba_for_gamut, downsample_premul_to_srgb


@fieldwise_init
struct FrameRgba(Copyable, Movable):
    """Rust `FrameRgba`: straight RGBA8 of one frame plus its gamut."""

    var width: Int
    var height: Int
    var rgba: List[UInt8]
    var gamut: ColorGamut


@fieldwise_init
struct CopyPixels(Copyable, Movable):
    """Rust `CopyPixels`. `straight` is True for `Straight`, False for `PremulMip0` (linear premultiplied bytes)."""

    var straight: Bool
    var width: Int
    var height: Int
    var bytes: List[UInt8]


@fieldwise_init
struct IntrinsicSize(Copyable, ImplicitlyCopyable):
    var has: Bool
    var w: Float32
    var h: Float32


def _side(v: Float32) -> Int:
    """Rust `side` closure: finite values round to at least 1; non-finite values map to `u32::MAX`."""
    if not isfinite(v):
        return 4294967295
    if v > Float32(4294967295.0):
        return 4294967295
    var r = round_half_away(v)
    if r < 1.0:
        r = 1.0
    return Int(r)


def round_half_away(v: Float32) -> Float32:
    var a = v if v >= Float32(0.0) else -v
    var f = Float32(Int(a))
    var r = f + Float32(1.0) if a - f >= Float32(0.5) else f
    return r if v >= Float32(0.0) else -r


def intrinsic_downsample_target(intrinsic: IntrinsicSize, full_w: Int, full_h: Int) -> Optional[Tuple[Int, Int]]:
    if not intrinsic.has:
        return None
    var nw = _side(intrinsic.w)
    var nh = _side(intrinsic.h)
    if nw <= full_w and nh <= full_h and not (nw == full_w and nh == full_h):
        return Optional[Tuple[Int, Int]]((nw, nh))
    return None


def decoded_intrinsic(d: Decoded) -> IntrinsicSize:
    return IntrinsicSize(d.has_intrinsic, d.intrinsic_w, d.intrinsic_h)


def with_decoded_copy_pixels(d: Decoded) raises -> Optional[CopyPixels]:
    """Rust `with_decoded_copy_pixels`, returning an owned `CopyPixels`."""
    if d.has_blocks:
        var r = d.blocks.decode_level_straight_rgba(0, d.gamut, True)
        return Optional[CopyPixels](CopyPixels(True, r[0], r[1], r[2].copy()))
    var first = d.mips.first()
    if not first:
        return None
    var mip = first.value().copy()
    var full_w = mip.width
    var full_h = mip.height
    var target = intrinsic_downsample_target(decoded_intrinsic(d), full_w, full_h)
    if target:
        var nt = target.value()
        try:
            var r = downsample_premul_to_srgb(full_w, full_h, mip.pixels, nt[0], nt[1], d.gamut)
            return Optional[CopyPixels](CopyPixels(True, r[0], r[1], r[2].copy()))
        except:
            return None
    if d.gamut != ColorGamut.Srgb:
        var rgba = straight_rgba_for_gamut(mip.pixels, d.gamut)
        return Optional[CopyPixels](CopyPixels(True, full_w, full_h, rgba^))
    return Optional[CopyPixels](CopyPixels(False, full_w, full_h, mip.pixels.copy()))


def decoded_to_rgba(d: Decoded) raises -> Optional[Tuple[Int, Int, List[UInt8]]]:
    """Rust `decoded_to_rgba`: straight sRGB RGBA8 of mip 0."""
    if d.has_blocks:
        return d.blocks.decode_level_straight_rgba(0, d.gamut, True)
    var first = d.mips.first()
    if not first:
        return None
    var mip = first.value().copy()
    var target = intrinsic_downsample_target(decoded_intrinsic(d), mip.width, mip.height)
    if target:
        var nt = target.value()
        try:
            return Optional[Tuple[Int, Int, List[UInt8]]](
                downsample_premul_to_srgb(mip.width, mip.height, mip.pixels, nt[0], nt[1], d.gamut)
            )
        except:
            return None
    return Optional[Tuple[Int, Int, List[UInt8]]]((mip.width, mip.height, straight_rgba_for_gamut(mip.pixels, d.gamut)))


def decoded_mip_count(d: Decoded) -> Int:
    return d.mip_count()


def decoded_mip_level_for(d: Decoded, drawn_w: Float32, drawn_h: Float32) -> Optional[Int]:
    return d.select_level(drawn_w, drawn_h)


def decoded_with_mip(d: Decoded, level: Int) raises -> Optional[Mip]:
    """Rust `Image::with_mip` (owned): mip `level` as `(width, height, pixels)`."""
    return d.mips.get(level)


def decoded_mip_to_rgba(d: Decoded, level: Int) raises -> Optional[Tuple[Int, Int, List[UInt8]]]:
    """Rust `Image::mip_to_rgba`: straight sRGB RGBA8 of one level."""
    if d.has_blocks:
        return d.blocks.decode_level_straight_rgba(level, d.gamut, True)
    var m = d.mips.get(level)
    if not m:
        return None
    var mip = m.value().copy()
    return Optional[Tuple[Int, Int, List[UInt8]]]((mip.width, mip.height, straight_rgba_for_gamut(mip.pixels, d.gamut)))


def decoded_frame_rgba(d: Decoded, index: Int) raises -> Optional[FrameRgba]:
    """Rust `Image::frame_rgba`. Still images have no motion, so index > 0 is None."""
    if index != 0:
        return None
    if d.has_blocks:
        var v = d.blocks.decode_level_straight_rgba(0, d.gamut, False)
        return Optional[FrameRgba](FrameRgba(v[0], v[1], v[2].copy(), d.gamut))
    var first = d.mips.first()
    if not first:
        return None
    var mip = first.value().copy()
    var rgba = straight_rgba_for_gamut(mip.pixels, ColorGamut.Srgb)
    return Optional[FrameRgba](FrameRgba(mip.width, mip.height, rgba^, d.gamut))
