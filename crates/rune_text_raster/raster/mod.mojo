# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Text glyph rasterization modules."""

from rune_text_raster.raster.bitmap import (
    rasterize_alpha,
    rasterize_color,
    rasterize_color_rgba,
)
from rune_text_raster.raster.coretext_match import (
    PHASES,
    coverage_exponent,
    glyph_x,
    quantisation_steps,
    unbake_platform_mask,
    windows_correction,
)
from rune_text_raster.raster.colr import (
    rasterize as rasterize_colr,
    rasterize_rgba as rasterize_colr_rgba,
)
from rune_text_raster.raster.color_glyph.mod import (
    ColorFaces,
    platform as rasterize_platform_color,
    platform_rgba as rasterize_platform_color_rgba,
    unpremultiply_rgba,
)
