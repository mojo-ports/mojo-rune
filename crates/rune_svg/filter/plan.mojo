# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/mod.rs (filter IR).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compatibility re-exports for the filter plan types (Rust `compile/mod.rs`, step 69.4).

The definitions moved to `rune_svg.compile_ir` (step 68.5), next to `DrawCmd`, because a
`FilterPrimKind` holds `List[DrawCmd]` and `DrawCmd` refers to its filter by arena index, the same
shape as `MaskPlan` and `PatternPlan`. New code imports from `rune_svg.compile_ir`; this module only
keeps existing imports working.
"""

from rune_svg.compile_ir import (
    CI_LINEAR_RGB,
    CI_SRGB,
    FI_NAMED,
    FI_PREVIOUS,
    FI_SOURCE_ALPHA,
    FI_SOURCE_GRAPHIC,
    FPK_BLEND,
    FPK_COLOR_MATRIX,
    FPK_COMPOSITE,
    FPK_DROP_SHADOW,
    FPK_FLOOD,
    FPK_GAUSSIAN_BLUR,
    FPK_IMAGE,
    FPK_MERGE,
    FPK_OFFSET,
    ColorInterp,
    FilterInput,
    FilterPlan,
    FilterPrim,
    FilterPrimKind,
    Rect4,
    Rgba8,
)
