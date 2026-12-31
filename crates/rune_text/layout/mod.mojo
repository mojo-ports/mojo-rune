# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aggregate exports and source module manifest for Rune text layout.

Mojo resolves sibling files directly, so the manifest records the full upstream module list while
this facade re-exports the layout pieces already ported. `run` is listed here; its `RunLayout`
implementation is supplied by step 50.1 with the TextSystem and atlas integration.
"""

from rune_text.layout.cache.mod import Cache, CachedElision, Entry, single_line_advance
from rune_text.layout.cache.fast import L1Cache, ShapeIndex
from rune_text.layout.cache.prob_ring import ProbRing
from rune_text.layout.cache_evict import (
    Cutoff,
    SlruPlan,
    SlruScratch,
    compute_cutoff,
    evict_shared_slru,
    evict_to,
)
import rune_text_types.tt_case_lines as `case`
import rune_text_types.tt_span_map as span_map


comptime LAYOUT_MODULES: String = (
    "box_decos,cache,columns,cursor,decorations,hash,id,indent,inline_fit,justify,"
    "line_break,line_metrics,ltr_units,mono_cells,pill_chips,pretty,rich,run,shape,"
    "shape_styles,shaper_gauge,span,symbol_spacing,tabular,underline"
)
comptime LAYOUT_TEST_MODULES: String = (
    "analysis_ascii_tests,inline_box_tests,justify_tests,line_height_mode_tests,"
    "mono_features_tests,shaper_tests,span_style_tests,trak_span_spacing_tests"
)


def layout_module_manifest() -> Tuple[String, String]:
    """Return the production and test-only sibling module declarations from layout.rs."""
    return (LAYOUT_MODULES, LAYOUT_TEST_MODULES)
