# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/rgba.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-place premultiplied-to-straight RGBA8/BGRA8 conversion for subtree capture readbacks.

Deviations from upstream: only the per-pixel rule is ported. The Rust SWAR block fast paths
(all-zero block, all-opaque swap) produce the same bytes as the per-pixel rule, so they are not
needed for correctness. The sRGB table is rebuilt on each call instead of cached in a OnceLock.
Module is flat (`subtree_rgba.mojo`), not under `subtree_capture/`.
"""
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_paint.types import round_away


def _recip_255(a: UInt8) -> UInt64:
    """`ceil(2^32 / a)` for `a` in `1..=255` (0 for `a == 0`)."""
    if a == 0:
        return 0
    var d = UInt64(a)
    var num = UInt64(1) << 32
    return (num + d - 1) // d


def _srgb_unpremul_lut() -> List[UInt8]:
    """254 rows (alpha 1..=254) of 256 columns, row-major: `lut[(a - 1) * 256 + c]`."""
    var decode = List[Float32]()
    for c in range(256):
        decode.append(srgb_decode(Float32(c) / 255.0))
    var lut = List[UInt8]()
    for idx in range(254):
        var alpha = Float32(idx + 1) / 255.0
        for c in range(256):
            var linear = decode[c] / alpha
            var enc = srgb_encode(min(max(linear, Float32(0.0)), Float32(1.0)))
            var v = Int(round_away(enc * 255.0))
            lut.append(UInt8(min(max(v, 0), 255)))
    return lut^


def _unpremul_pixels[bgra: Bool, srgb: Bool](mut pixels: List[UInt8]):
    var lut = List[UInt8]()
    if srgb:
        lut = _srgb_unpremul_lut()
    var n = len(pixels) // 4
    for q in range(n):
        var o = 4 * q
        var a = pixels[o + 3]
        if a == 0:
            pixels[o] = 0
            pixels[o + 1] = 0
            pixels[o + 2] = 0
        elif a == 255:
            if bgra:
                var t = pixels[o]
                pixels[o] = pixels[o + 2]
                pixels[o + 2] = t
        else:
            var r: UInt8
            var b: UInt8
            if bgra:
                r = pixels[o + 2]
                b = pixels[o]
            else:
                r = pixels[o]
                b = pixels[o + 2]
            var g = pixels[o + 1]
            if srgb:
                var row = (Int(a) - 1) * 256
                pixels[o] = lut[row + Int(r)]
                pixels[o + 1] = lut[row + Int(g)]
                pixels[o + 2] = lut[row + Int(b)]
            else:
                var recip = _recip_255(a)
                var half = UInt64(a >> 1)
                pixels[o] = UInt8(min((((UInt64(r) * 255 + half) * recip) >> 32), UInt64(255)))
                pixels[o + 1] = UInt8(min((((UInt64(g) * 255 + half) * recip) >> 32), UInt64(255)))
                pixels[o + 2] = UInt8(min((((UInt64(b) * 255 + half) * recip) >> 32), UInt64(255)))


def straight_alpha(mut pixels: List[UInt8]):
    """Un-premultiplies `*Srgb` target RGBA8 pixels into straight sRGB bytes."""
    _unpremul_pixels[False, True](pixels)


def premul_to_straight_rgba(mut pixels: List[UInt8], bgra: Bool, srgb_target: Bool):
    """Converts premultiplied RGBA8/BGRA8 target pixels in place into straight RGBA8 pixels."""
    if bgra and srgb_target:
        _unpremul_pixels[True, True](pixels)
    elif bgra:
        _unpremul_pixels[True, False](pixels)
    elif srgb_target:
        _unpremul_pixels[False, True](pixels)
    else:
        _unpremul_pixels[False, False](pixels)
