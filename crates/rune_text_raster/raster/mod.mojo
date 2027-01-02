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
from rune_text_raster.raster.subpixel import (
    SubpixelState,
    cached_system_order,
    detect_system,
    from_dwrite_pixel_geometry,
    from_fontconfig_rgba,
    from_windows_font_smoothing,
    from_windows_orientation,
    from_windows_smoothing,
    notify_system_font_smoothing_change,
    parse_rgba_name,
    parse_xft_rgba,
    parse_xsettings_rgba,
    refresh_system_font_smoothing,
    refresh_system_order,
    swap_lcd_bgr,
    system_font_smoothing,
    system_font_smoothing_gen,
    system_order,
)
from rune_text_raster.raster.support import RasterSupportState, lcd_ok
from rune_text_raster.raster.state import RasterState
from rune_text_raster.raster.windfoil.mod import (
    GaspCache,
    ResolvedOutlineRun,
    face_kind,
    gasp_grid_fits,
    gpu_mask_needs_cg_hint,
    is_tt_hinted,
    mask_box,
    outline_hinting_with,
    pen_phase,
    smoothing_from_key_tag,
)
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_raster.raster.apple_hvgl import (
    Faces as HvglFaces,
    HvglRaster,
    Job as HvglJob,
    is_hvgl_only,
    rasterize_alpha as rasterize_hvgl_alpha,
)
from rune_text_raster.raster.macos.mod import (
    WHITE_BUCKET,
    hvgl_raster_colors,
    recover_hvgl_coverage,
)
from rune_text_raster.raster.synthetic_bold import (
    ADVANCE as SYNTHETIC_BOLD_ADVANCE,
    BoldScratch,
    dilate_alpha,
    rasterize_mask as rasterize_synthetic_bold,
    rasterize_unhinted_mask,
    stroke as synthetic_bold_stroke,
)
