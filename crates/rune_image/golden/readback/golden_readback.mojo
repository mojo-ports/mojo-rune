# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/readback/rust_driver (upstream readback.rs free functions, step 72.10).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/readback/golden_readback.mojo
Inputs come from the same LCG as the Rust driver. Output bytes are printed as lowercase hex.
Diff the two outputs; the golden diff must be empty.
"""

from rune_image.lib import ColorGamut
from rune_image.decoded import Decoded, Mip, mip_chain_from_mip0_only
from rune_image.readback import (
    CopyPixels,
    with_decoded_copy_pixels,
    decoded_to_rgba,
    decoded_frame_rgba,
    decoded_mip_count,
    decoded_mip_to_rgba,
)


def hex_of(data: List[UInt8]) -> String:
    var h = String("0123456789abcdef")
    var s = String("")
    for b in data:
        var v = Int(b)
        s += String(h[byte=v >> 4]) + String(h[byte=v & 15])
    return s


def gamut_of(gi: Int) -> ColorGamut:
    if gi == 0:
        return ColorGamut.Srgb
    if gi == 1:
        return ColorGamut.DisplayP3
    return ColorGamut.Bt2020


struct Lcg(Movable):
    var x: Int

    def __init__(out self, seed: Int):
        self.x = seed

    def next(mut self, m: Int) -> Int:
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % m


def main() raises:
    var rng = Lcg(1)
    for idx in range(300):
        var w = 1 + rng.next(6)
        var h = 1 + rng.next(6)
        var gi = rng.next(3)
        var n = w * h * 4
        var px = List[UInt8]()
        for _ in range(n):
            px.append(UInt8(rng.next(256)))
        for p in range(w * h):
            var sel = rng.next(4)
            if sel == 0:
                px[p * 4 + 3] = 0
            elif sel == 1:
                px[p * 4 + 3] = 255
            else:
                px[p * 4 + 3] = UInt8(rng.next(256))
        var isel = rng.next(3)
        var has_intrinsic = False
        var iw = Float32(0.0)
        var ih = Float32(0.0)
        if isel == 1:
            has_intrinsic = True
            iw = Float32(w)
            ih = Float32(h)
        elif isel == 2:
            has_intrinsic = True
            iw = Float32(w + rng.next(3))
            ih = Float32(h + rng.next(3))
        # Single-level chain (`with_mips(false)`): the golden does not build sub-mips (step 72 lazy part).
        var mip0 = Mip(w, h, px^)
        var d = Decoded(mip_chain_from_mip0_only(mip0^), gamut_of(gi))
        d.has_intrinsic = has_intrinsic
        d.intrinsic_w = iw
        d.intrinsic_h = ih

        var copy = with_decoded_copy_pixels(d)
        if copy:
            var c = copy.value().copy()
            var kind = String("straight") if c.straight else String("premul")
            print("copy", idx, gi, kind, c.width, c.height, hex_of(c.bytes))
        else:
            print("copy", idx, gi, "none")

        var rgba = decoded_to_rgba(d)
        if rgba:
            var r = rgba.value().copy()
            print("rgba", idx, gi, r[0], r[1], hex_of(r[2]))
        else:
            print("rgba", idx, gi, "none")

        var frame = decoded_frame_rgba(d, 0)
        if frame:
            var f = frame.value().copy()
            print("frame0", idx, gi, f.width, f.height, hex_of(f.rgba))
        else:
            print("frame0", idx, gi, "none")

        print("count", idx, gi, decoded_mip_count(d))
        for level in range(2):
            var m = decoded_mip_to_rgba(d, level)
            if m:
                var v = m.value().copy()
                print("mip", idx, gi, level, v[0], v[1], hex_of(v[2]))
            else:
                print("mip", idx, gi, level, "none")
