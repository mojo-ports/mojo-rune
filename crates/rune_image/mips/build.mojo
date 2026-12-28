# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs (build_mip0 family)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mip level 0 construction: straight-alpha sRGB RGBA8 to linear-premultiplied sRGB-encoded RGBA8.

Deviation (step 71 scope): only `build_mip0` (validation, premultiply, `has_alpha`) is ported. Mip 1
(`build_mip1_straight`) and the sub-mip pyramid (`build_sub_mips`) need `downsample_mip_rows` and
belong to step 72 (mips). Chains that would need them raise NotPorted in `decoded.mojo`/`image.mojo`.
"""

from rune_image.lib import MAX_SIDE, ImageError
from rune_image.decoded import Mip
from rune_image.mips.srgb import Srgb, srgb_table


def validate_mip0_bytes(width: Int, height: Int, n: Int) raises:
    if width == 0 or height == 0 or width > MAX_SIDE or height > MAX_SIDE or n != width * height * 4:
        raise Error("ImageError(\"RGBA image dimensions or byte length are invalid\")")


def premul_rgba_pixel(mut px: List[UInt8], base: Int, srgb: Srgb):
    """Rust `premul_rgba_pixel`: opaque pixels unchanged, transparent zeroed, the rest premultiplied in linear light."""
    var a = px[base + 3]
    if a == 255:
        return
    if a == 0:
        px[base] = 0
        px[base + 1] = 0
        px[base + 2] = 0
        px[base + 3] = 0
        return
    var a32 = Int(a)
    for c in range(3):
        var lin = UInt16((Int(srgb.decode_u16[Int(px[base + c])]) * a32 + 127) // 255)
        px[base + c] = srgb.encode_u16(lin, a)


def premul_rgba_in_place(mut px: List[UInt8]) -> Bool:
    """Premultiplies every pixel; returns True when any pixel is not opaque."""
    var srgb = srgb_table()
    var has_alpha = False
    var n = len(px) // 4
    for p in range(n):
        var base = p * 4
        if px[base + 3] != 255:
            has_alpha = True
            premul_rgba_pixel(px, base, srgb)
    return has_alpha


def build_mip0(width: Int, height: Int, bytes: List[UInt8]) raises -> Tuple[Mip, Bool]:
    """Rust `build_mip0`: copies `bytes` and premultiplies; returns `(mip0, has_alpha)`."""
    validate_mip0_bytes(width, height, len(bytes))
    var px = bytes.copy()
    var has_alpha = premul_rgba_in_place(px)
    return (Mip(width, height, px^), has_alpha)
