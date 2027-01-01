# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared text-raster records and helpers used across the atlas, mask and icon modules.

This is the import-cycle boundary for the types already ported in `shared/`. Source parts that
own the implementations import these names here instead of defining another copy.
"""

from rune_text_raster.shared.anim_eval import LayerPool, local_ctm_is_safe
from rune_text_raster.shared.anim_overrides import NodeOverrides
from rune_text_raster.shared.animated_icons import AnimatedIcons
from rune_text_raster.shared.anim_parse_types import (
    AttrKind,
    BaseGeom,
    CalcMode,
    CompiledAnim,
    DashArray,
    El,
    KeyVal,
    Op,
    PaintProps,
    Spline,
    Track,
    TrackValues,
    MAX_ANIMATIONS,
    MAX_ATTRS_PER_TAG,
    MAX_CLOCK_SECS,
    MAX_COORD,
    MAX_DEPTH,
    MAX_ELEMENTS,
    MAX_KEYFRAMES,
    MAX_LAYERS,
    MAX_PATH_BYTES,
    MAX_PATH_COMMANDS,
    MAX_POINTS_NUMBERS,
    MAX_REPEAT_COUNT,
    MAX_SCALE,
    MAX_SHAPES,
    MAX_SKEW_DEG,
    MAX_STROKE_WIDTH,
    MAX_SVG_BYTES,
    MAX_TRANSFORM_OPS,
    MIN_DUR_SECS,
    MIN_SPLINE_Y,
    MAX_SPLINE_Y,
    MIN_VIEW_DIM,
    MAX_DASH_ARRAY,
    MAX_DASH_VAL,
    MAX_DASH_SEGMENTS,
    MAX_DASH_SUBDIVISIONS,
)
from rune_text_raster.shared.anim_types import AnimState, AnimatedQuad, PlaybackInput
from rune_text_raster.shared.anim_render_types import RenderScope, ResolvedPaint
from rune_text_raster.shared.atlas_page import AtlasPage
from rune_text_raster.shared.atlas_glyph import AtlasGlyph
from rune_text_raster.shared.anim_slots import (
    EvalResult,
    PlanEntry,
    PlanTable,
    ProbedFrame,
    ProbedMeta,
    SlotEntry,
    SlotKey,
    SlotPair,
    SlotTable,
    evict_dynamic_entry,
    evict_dynamic_plans_for,
    make_quad,
    slot_key,
    trim_slots,
)
from rune_text_raster.shared.atlas_quad import GlyphQuad, IconKey
from rune_text_raster.shared.color_icons import ColorIcons
from rune_text_raster.shared.dynamic_icon_cache import DynamicIconCache
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_raster.shared.glyph_key import GlyphKey, GlyphMap
from rune_text_raster.shared.gpu_mask_scratch import (
    FaceKey,
    GpuMaskScratch,
    HintKey,
    HintMetrics,
)
from rune_text_raster.shared.outline_epoch import (
    drain_page_gpu_keys,
    push_fill,
    remove_gpu_key_inner,
    swap_remove_gpu_key_at,
)
from rune_text_raster.shared.shelf import Shelf, Use
from rune_text_raster.shared.sparse import (
    CpuSlot,
    DirtyRect,
    DrainResult,
    RowBand,
    SparseEntry,
    SparsePage,
    UploadBox,
    UploadRect,
    clamp_rows,
    ensure_rows,
    mark_dirty,
    union_rows,
)
from rune_paint.atlas import QueuedFill
from rune_text_raster.outline.store.mod import OutlineStore


def forget_on_shelf(
    mut shelf: Shelf,
    mut pages: List[AtlasPage],
    page: Int,
    x: UInt16,
    y: UInt16,
    texels: UInt32,
):
    """Forgets one glyph slot on page zero or an overflow page, if that page is present.

    The upstream `AtlasGlyph` argument is passed as its `(x, y, texels)` fields to keep the
    shared atlas-page record independent of the atlas module that defines `AtlasGlyph`.
    """
    if page == 0:
        shelf.forget(x, y, texels)
    elif page > 0 and page - 1 < len(pages):
        pages[page - 1].shelf.forget(x, y, texels)


def record(store: OutlineStore, fills: List[Tuple[Int, List[QueuedFill]]]):
    """Debug fill recording hook; profiling and recording hooks are inert until step 149.

    `store` and `fills` stay in the signature so step 52.8 can import the shared hook.
    """
    _ = store.generation
    _ = len(fills)
