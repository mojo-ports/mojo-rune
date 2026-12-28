# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/image.rs (value half)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Image`: a decoded image value, and the still-image decode that fills it.

Deviation (step 71 scope): the Rust `Image` is a shared `Arc<State>` handle with pending, followers,
wakers, panic capture, cache residency and GPU state (`image/finish.rs`, `cache`). Those are runtime
parts for steps 72 and 73 and are not ported. This value owns its `Decoded` directly and reports the
same geometry, gamut, byte and readback answers as the Rust accessors for a finished still image.
Animations (`motion`) and SVG (`intrinsic`) are not produced here.
"""

from rune_image.lib import ColorGamut
from rune_image.limits import ImageLimits
from rune_image.decode.still import StillRaster
from rune_image.decode.raster import decode_still_raster
from rune_image.decoded import Decoded, Mip, MipChain, mip_chain_from_mip0, mip_chain_from_mip0_only
from rune_image.mips.build import build_mip0
from rune_image.readback import CopyPixels, FrameRgba, with_decoded_copy_pixels, decoded_to_rgba
from rune_image.readback import decoded_mip_count, decoded_mip_level_for, decoded_with_mip, decoded_mip_to_rgba, decoded_frame_rgba
from rune_image.place import ImageFilter


struct Image(Copyable, Movable):
    var decoded: Decoded

    def __init__(out self, var decoded: Decoded):
        self.decoded = decoded^

    def size(self) -> Optional[Tuple[Int, Int]]:
        return self.decoded.size()

    def intrinsic_size(self) -> Optional[Tuple[Float32, Float32]]:
        """Rust `intrinsic_size`: the SVG intrinsic size, else the raster size."""
        if self.decoded.has_intrinsic:
            return Optional[Tuple[Float32, Float32]]((self.decoded.intrinsic_w, self.decoded.intrinsic_h))
        var s = self.decoded.size()
        if s:
            var v = s.value()
            return Optional[Tuple[Float32, Float32]]((Float32(v[0]), Float32(v[1])))
        return None

    def decoded_bytes(self) -> Int:
        return self.decoded.decoded_bytes()

    def is_animated(self) -> Bool:
        return False

    def frame_count(self) -> Int:
        return 1

    def gamut(self) -> ColorGamut:
        return self.decoded.gamut

    def opaque(self) -> Bool:
        return self.decoded.opaque

    def mip_count(self) -> Int:
        return decoded_mip_count(self.decoded)

    def mip_level_for(self, drawn_w: Float32, drawn_h: Float32) -> Optional[Int]:
        return decoded_mip_level_for(self.decoded, drawn_w, drawn_h)

    def with_mip(self, level: Int) raises -> Optional[Mip]:
        return decoded_with_mip(self.decoded, level)

    def mip_to_rgba(self, level: Int) raises -> Optional[Tuple[Int, Int, List[UInt8]]]:
        return decoded_mip_to_rgba(self.decoded, level)

    def to_rgba(self) raises -> Optional[Tuple[Int, Int, List[UInt8]]]:
        return decoded_to_rgba(self.decoded)

    def frame_rgba(self, index: Int) raises -> Optional[FrameRgba]:
        return decoded_frame_rgba(self.decoded, index)

    def with_copy_pixels(self) raises -> Optional[CopyPixels]:
        return with_decoded_copy_pixels(self.decoded)


def decode_still_to_decoded(bytes: List[UInt8], limits: ImageLimits) raises -> Decoded:
    """Still raster decode to a `Decoded` with linear-premultiplied mip 0 (Rust `mip_chain_with_options_alive`).

    Translucent images with mips on record `mip1_pending`: mip 1 itself is step 72 (see `decoded.mojo`).
    """
    var sr = decode_still_raster(bytes, limits)
    var built = build_mip0(sr.width, sr.height, sr.rgba)
    var mip0 = built[0].copy()
    var has_alpha = built[1]
    var chain: MipChain
    if not limits.mips:
        chain = mip_chain_from_mip0_only(mip0^)
    else:
        chain = mip_chain_from_mip0(mip0^)
        # Rust builds mip 1 here when translucent and larger than 1x1; deferred (see decoded.mojo).
        chain.mip1_pending = (sr.width > 1 or sr.height > 1) and has_alpha
    var d = Decoded(chain^, sr.gamut)
    d.opaque = not has_alpha
    if sr.has_intrinsic:
        d.has_intrinsic = True
        d.intrinsic_w = sr.intrinsic_w
        d.intrinsic_h = sr.intrinsic_h
    return d^


def image_from_bytes(bytes: List[UInt8], limits: ImageLimits) raises -> Image:
    return Image(decode_still_to_decoded(bytes, limits))
