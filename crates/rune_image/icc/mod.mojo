# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/icc/mod.rs (partial)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Colour-tag helpers needed by the step-71 still decoders.

Partial port: only the CICP-to-gamut table (`cicp_gamut`) and the untagged/CICP-only
classification. Embedded ICC profile conversion belongs to step 73 and is rejected here with an
error rather than silently ignored.
"""

from rune_image.lib import ColorGamut, ImageError


def cicp_gamut(primaries: Int, transfer: Int, matrix: Int, full_range: Bool) -> Optional[ColorGamut]:
    if matrix != 0 or not full_range or not (transfer == 1 or transfer == 13):
        return Optional[ColorGamut]()
    if primaries == 12:
        return Optional[ColorGamut](ColorGamut.DisplayP3)
    if primaries == 9:
        return Optional[ColorGamut](ColorGamut.Bt2020)
    if primaries == 1:
        return Optional[ColorGamut](ColorGamut.Srgb)
    return Optional[ColorGamut]()


def classify_untagged(has_icc: Bool, cicp: Optional[ColorGamut]) raises -> ColorGamut:
    """Gamut tag for a decode with no ICC profile: the CICP gamut, else sRGB.

    Raises when an ICC profile is present, since its conversion is not ported (step 73).
    """
    if has_icc:
        raise Error("ImageError(\"embedded ICC profile conversion is not ported (step 73)\")")
    if cicp:
        return cicp.value()
    return ColorGamut.Srgb
