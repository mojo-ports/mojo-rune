# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/avif/limits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pre-decode ISO-BMFF and AV1 header validation so oversized or malformed AVIF inputs fail
before the native decoder or the browser allocates raster buffers.

Deviation (2026-12-28, step 73.1): the Rust `pub(super) use` re-exports become plain functions here
(`inspect_with`, `too_large`), and the `#[cfg(test)]` wrappers (`check`, `check_with`, `inspect`) are
ported as ordinary functions over `header/bmff.mojo`. Mojo 1.3 has no re-export form, so callers
import the real definitions from `rune_image.header.bmff`.
"""

from rune_image.lib import ImageError
from rune_image.limits import ImageLimits, limits_new
from rune_image.header.bmff import avif_inspect_with_dims, avif_too_large


def too_large() -> ImageError:
    """Rust `avif::limits::too_large` (re-export of `header::bmff::avif_too_large`)."""
    return avif_too_large()


def inspect_with(bytes: List[UInt8], limits: ImageLimits) raises -> Optional[List[UInt8]]:
    """Rust `inspect_with`: validates under `limits` and returns the embedded primary ICC profile."""
    var r = avif_inspect_with_dims(bytes, limits)
    if r.has_icc:
        return Optional[List[UInt8]](r.icc.copy())
    return Optional[List[UInt8]]()


def check_with(bytes: List[UInt8], limits: ImageLimits) raises:
    """Rust `check_with` (test wrapper): `avif_inspect_with_dims` discarding the result."""
    _ = avif_inspect_with_dims(bytes, limits)


def check(bytes: List[UInt8]) raises:
    """Rust `check` (test wrapper): `check_with` under the default limits."""
    check_with(bytes, limits_new())


def inspect(bytes: List[UInt8]) raises -> Optional[List[UInt8]]:
    """Rust `inspect` (test wrapper): `inspect_with` under the default limits."""
    return inspect_with(bytes, limits_new())
