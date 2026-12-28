# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels/encode.rs (owned frames)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Synchronous PNG encoding of `Pixels` (`to_png`).

Deviation: only the owned straight-alpha frame path is ported. Rust's shared (`Arc`), GPU-only
resident and decoded mip frames and the async variant depend on the runtime frame store (steps 72/73).
Wide-gamut frames are converted to sRGB through `to_rgba` before encoding, as in Rust.
"""

from rune_image.pixels.mod import Pixels, to_rgba
from rune_image.png_encode import encode_png_rgba8


def pixels_to_png(p: Pixels) raises -> List[UInt8]:
    var frame = to_rgba(p)
    if not frame.ok:
        raise Error("ImageError(\"cannot encode empty pixels as PNG\")")
    return encode_png_rgba8(frame.width, frame.height, frame.bytes)
