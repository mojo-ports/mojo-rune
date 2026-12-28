# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/heif/stub.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fallback `heif` module (step 73.7): the build without the opt-in `heif` feature.

Ported: `HeifError` (with its Display and `From` into `ImageError`), `heif_available`,
`heif_release`, and the feature-disabled `rgba_with_limits`. Not ported: `heif/mod.rs` and
`heif/codec.rs` (the libheif path), and the `abi`/`guard` submodules (cfg-gated on `avif`).

Deviations: Rust `cfg` attributes resolve to the default feature set (`runtime` on, `heif` off),
so `rgba_with_limits` always raises `FeatureDisabled`. The `CodecUnavailable` branch of the Rust
`heif`-on path is therefore unreachable here and is not ported as a separate function.
Rust `Result<_, HeifError>` becomes `raises HeifError`.
"""

from rune_image.lib import ColorGamut, ImageError
from rune_image.limits import ImageLimits


union HeifError(Copyable):
    """Structured error of the HEIF/HEIC still decoder (Rust `HeifError`, non-exhaustive)."""

    case FeatureDisabled()
    case CodecUnavailable(String)
    case OverBudget(UInt32, UInt32)
    case InvalidInput(String)
    case DecodeFailed(String)


def heif_error_text(err: HeifError) -> String:
    """Rust `impl Display for HeifError`."""
    match err:
        case HeifError.FeatureDisabled():
            return "HEIF/HEIC images need rune's `heif` feature"
        case HeifError.CodecUnavailable(msg):
            return "HEIF/HEIC codec unavailable: " + msg
        case HeifError.OverBudget(width, height):
            if width == UInt32(0) and height == UInt32(0):
                return "HEIF/HEIC image exceeds pixel budget"
            return "HEIF/HEIC image " + String(width) + "×" + String(height) + " exceeds pixel budget"
        case HeifError.InvalidInput(msg):
            return "HEIF/HEIC: " + msg
        case HeifError.DecodeFailed(msg):
            return "HEIF/HEIC decode failed: " + msg


def heif_to_image_error(err: HeifError) -> ImageError:
    """Rust `impl From<HeifError> for ImageError`: `ImageError(err.to_string())`."""
    return ImageError(heif_error_text(err))


def heif_available() -> Bool:
    """Rust `heif_available()`: always false in the stub build."""
    return False


def heif_release() -> Bool:
    """Rust `heif_release()`: always false in the stub build (nothing is loaded)."""
    return False


def rgba_with_limits(data: List[UInt8], limits: ImageLimits) raises HeifError -> Tuple[UInt32, UInt32, List[UInt8], ColorGamut]:
    """Rust `rgba_with_limits` for the `runtime`-on, `heif`-off build: always `FeatureDisabled`."""
    raise HeifError.FeatureDisabled()
