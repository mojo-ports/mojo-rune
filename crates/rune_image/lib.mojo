# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate-root shared types: decode ceilings, `ColorGamut`, `ImageError`.

Deviation: the Rust crate root also re-exports runtime modules (cache, atlas, GPU, SVG, ...);
those are not ported in step 71 and are not represented here.
"""

comptime MAX_SIDE: Int = 8192
comptime MAX_PIXELS: Int = 8192 * 8192
comptime MAX_ALLOC: Int = 256 * 1024 * 1024


enum ColorGamut(Copyable, ImplicitlyCopyable, Equatable):
    """Colour gamut of a decoded image's stored 8-bit pixels (`Srgb` is the default)."""

    case Srgb
    case DisplayP3
    case Bt2020


@fieldwise_init
struct ImageError(Copyable, Movable):
    """Rust `ImageError(pub String)`."""

    var message: String


def not_ported(what: String) -> Error:
    """Raised for code paths that belong to a later rune-image step (mips area resampling,
    ICC conversion, codecs not yet ported). Never used to hide a wrong result."""
    return Error("NotPorted(" + what + ")")


enum RasterFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Container/codec family reported by probing (Rust `RasterFormat`)."""

    case Png
    case Jpeg
    case Gif
    case Webp
    case Bmp
    case Ico
    case Avif
    case Jxl
    case Exr
    case Ktx2
    case Heif
