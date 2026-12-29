# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/mod.rs.
# Surface module: the path container (Rect, Verb, Segment, PathBuf, PathBuilder) lives in
# rune_svg.path_data; the submodules are rune_svg.path_stroke.{bezier,conic,dash,geom}.
# The stroker (PathStroker, Stroke) is step 69.7 and is not here.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Path stroke surface: re-exports the path model and the dash, bezier, conic and geom parts."""

from rune_svg.path_data import (
    PathBuf,
    PathBuilder,
    Rect,
    Segment,
    SegmentsIter,
    VERB_CLOSE,
    VERB_CONIC,
    VERB_CUBIC,
    VERB_LINE,
    VERB_MOVE,
    VERB_QUAD,
)
from rune_svg.path_stroke.dash import (
    DashScratch,
    EMIT_BUDGET_EXCEEDED,
    EMIT_DASHED,
    EMIT_EMPTY,
    MAX_RES_SCALE,
    MIN_RES_SCALE,
    emit_dashed,
    measure_contours,
)
from rune_svg.path_stroke.geom import compute_resolution_scale
