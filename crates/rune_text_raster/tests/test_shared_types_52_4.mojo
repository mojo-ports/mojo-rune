# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks that the shared 52.4 names are available through the import-cycle boundary."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_svg.geom import Transform
from rune_text_types.tt_icon import Facing
from rune_text_types.tt_icon_data import IconCacheKey
from rune_text_raster.shared_types_52_4 import (
    AnimatedIcons,
    AnimState,
    AtlasPage,
    AtlasGlyph,
    CompiledAnim,
    DashArray,
    FaceKind,
    GpuMaskScratch,
    NodeOverrides,
    PaintProps,
    PlanEntry,
    PlanTable,
    PlaybackInput,
    RowBand,
    RenderScope,
    ResolvedPaint,
    Shelf,
    SlotEntry,
    SlotKey,
    SlotPair,
    SlotTable,
    SparsePage,
    Track,
    Op,
    clamp_rows,
    evict_dynamic_entry,
    evict_dynamic_plans_for,
    ensure_rows,
    forget_on_shelf,
    GlyphKey,
    make_quad,
    push_fill,
    record,
    local_ctm_is_safe,
    slot_key,
    trim_slots,
    union_rows,
)
from rune_paint.atlas import QueuedFill
from rune_text_raster.outline.store.mod import OutlineStore


def test_shared_types_52_4_import_boundary() raises:
    var face = FaceKind.Plain
    assert_equal(Int(face == FaceKind.Plain), 1)
    var state = AnimState.Moving()
    assert_equal(state.tag(), 0)
    var playback = PlaybackInput.auto()
    assert_true(not playback.reduced_motion)
    var key = slot_key(
        IconCacheKey.Static(0),
        UInt32(24),
        Float32(24.0),
        Facing.Upright,
        UInt16(0),
        AnimRate.ICON_DEFAULT(),
        True,
        AnimPlayback.AUTO(),
        UInt64(42),
    )
    assert_equal(key.scope, UInt64(0))
    assert_equal(key.px_packed, UInt32(24))
    var quad = make_quad(
        AtlasGlyph.new(0, UInt32(10), UInt32(20), UInt32(3), UInt32(4), 0, 0, False),
        SIMD[DType.float32, 2](3.0, 4.0),
        UInt32(10),
    )
    assert_equal(quad.rect[2], Float32(10.0))
    assert_equal(quad.uv[0], Float32(11.0))
    assert_equal(quad.uv[1], Float32(21.0))
    var plans = PlanTable()
    var slots = SlotTable()
    var plan_bytes = 0
    var cov_bytes = 0
    assert_true(not evict_dynamic_entry(UInt64(7), plans, plan_bytes, slots, cov_bytes))
    var dynamic_key = IconCacheKey.Dynamic(UInt64(7))
    var dynamic_slot_key = SlotKey(dynamic_key, UInt32(0), UInt16(0), UInt32(0), UInt64(0))
    var plan = CompiledAnim(List[Float32](), List[Op](), List[Track](), 0, False)
    var plan_entry = PlanEntry(plan^, UInt64(1))
    plans.insert(dynamic_key, plan_entry^)
    plan_bytes = 56
    var dynamic_entry = SlotEntry(
        SlotPair(None, None),
        UInt8(0),
        UInt64(0),
        List[UInt8](length=3, fill=UInt8(0)),
        Float64(0.0),
        Float64(0.0),
        False,
        AnimPlayback.AUTO(),
        AnimState.Moving(),
        None,
        False,
        UInt64(1),
        True,
    )
    slots.insert(dynamic_slot_key, dynamic_entry^)
    cov_bytes = 3
    assert_true(evict_dynamic_entry(UInt64(7), plans, plan_bytes, slots, cov_bytes))
    assert_equal(plans.len(), 0)
    assert_equal(slots.len(), 0)
    assert_equal(plan_bytes, 0)
    assert_equal(cov_bytes, 0)
    var plan_again = CompiledAnim(List[Float32](), List[Op](), List[Track](), 0, False)
    var plan_entry_again = PlanEntry(plan_again^, UInt64(2))
    plans.insert(dynamic_key, plan_entry_again^)
    plan_bytes = 56
    evict_dynamic_plans_for(
        plans,
        plan_bytes,
        slots,
        cov_bytes,
        IconCacheKey.Static(0),
        True,
        0,
        1,
        0,
        1024,
    )
    assert_equal(plans.len(), 0)
    assert_equal(plan_bytes, 0)
    var slot_bytes = List[UInt8](length=3, fill=UInt8(0))
    var slot_pair = SlotPair(None, None)
    var entry = SlotEntry(
        slot_pair^,
        UInt8(0),
        UInt64(0),
        slot_bytes^,
        Float64(0.0),
        Float64(0.0),
        False,
        AnimPlayback.AUTO(),
        AnimState.Moving(),
        None,
        False,
        UInt64(1),
        True,
    )
    slots.insert(key, entry^)
    assert_equal(slots.len(), 1)
    assert_equal(trim_slots(slots, True), 3)
    var animations = AnimatedIcons()
    assert_true(not animations.has_any)
    var overrides = NodeOverrides()
    assert_true(not overrides.has_any)
    overrides.apply_num(0, Float32(2.0), False)
    assert_equal(overrides.resolve(0, Float32(7.0)), Float32(2.0))
    overrides.apply_dash(DashArray.none(), False)
    var no_dash = overrides.resolve_dash(DashArray.none())
    assert_equal(no_dash.len, 0)
    var props = PaintProps(None, None, None, None, None, None, None, None, None, None, None)
    var resolved = ResolvedPaint()
    var inherited = resolved.inherit(props, overrides)
    assert_equal(inherited.stroke_width, Float32(1.0))
    var scope = RenderScope(Transform.identity(), True, inherited^, False)
    assert_true(local_ctm_is_safe(scope.ctm))
    var shelf = Shelf(UInt64(0))
    assert_equal(shelf.age, UInt64(0))
    var page = SparsePage()
    assert_true(not page.has_masks())
    var atlas_page = AtlasPage(UInt64(0), UInt64(1))
    assert_equal(atlas_page.epoch, UInt64(1))
    var atlas_pages = List[AtlasPage]()
    var overflow_page = AtlasPage(UInt64(0), UInt64(2))
    var allocation = overflow_page.shelf.alloc(UInt32(3), UInt32(4))
    var pos = allocation.take()
    atlas_pages.append(overflow_page^)
    forget_on_shelf(shelf, atlas_pages, 1, UInt16(pos[0]), UInt16(pos[1]), UInt32(2))
    assert_equal(atlas_pages[0].shelf.packed_texels, UInt32(10))
    var scratch = GpuMaskScratch()
    assert_equal(scratch.store_generation(), 0)
    var outline_store = OutlineStore()
    var fill_groups = List[Tuple[Int, List[QueuedFill]]]()
    record(outline_store, fill_groups)
    var rows = clamp_rows(RowBand(True, 2, 4))
    assert_equal(rows.y0, 2)
    assert_equal(union_rows(rows, RowBand(True, 5, 7)).y1, 7)
    var bytes = List[UInt8]()
    ensure_rows(bytes, 128)
    assert_equal(len(bytes), 128 * 2048)
    var fills = List[List[GlyphKey]]()
    push_fill(fills, 0, GlyphKey(0, 0, 0, 0, 0))
    assert_equal(len(fills[0]), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
