# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/diagram_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the diagram path cache: analytic compilation, typed fallbacks, store headroom and
texel caps, LRU and byte caps, residency across frames, and the negative rejection cache.

Deviations: `PathBudget`'s `with_*` builders are not in the port, so the `budget_with_*` helpers
below set the fields directly. The `procwatch` gauge assertions are dropped (gauges are not
ported); `gauge_bytes` is checked against the cache's own accounting."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_paint.atlas import OutlineSupport
from rune_shape.shape_gradient import F2, F4
from rune_shape.stroke_core import FillRule
from rune_shape.shape_diagram import (
    DiagramPathSpec, DiagramPathTransform, PathBudget, PathCommand, PAINT_GRADIENT,
    FB_NONE, FB_UNSUPPORTED_FILL_RULE, FB_STROKED_PATH, FB_UNSUPPORTED_PAINT,
    FB_UNSUPPORTED_CLIP_OR_MASK, FB_ALIASED_FILL_REQUESTED, FB_OPEN_CONTOUR,
    FB_NON_UNIFORM_OR_PROJECTIVE, FB_TOTAL_CURVE_BUDGET, FB_PROJECTED_AREA_BUDGET,
    FB_SELF_INTERSECTING, FB_RECORD_OFFSET_OVERFLOW, FB_OUTLINE_STORE_CAPACITY,
    FB_OUTLINES_UNAVAILABLE, FB_BAND_CURVE_BUDGET,
)
from rune_text_raster.outline.cover import coverage
from rune_text_raster.outline.store.backing import WIDTH
from rune_text_raster.outline.diagram.mod import (
    DiagramOutline, compile_diagram_path, classify_diagram_path,
)
from rune_text_raster.outline.diagram.entries import (
    DiagramPathCache, CompiledDiagramPath, DEFAULT_DIAGRAM_CACHE_MAX_ENTRIES,
)


def budget_with_total(b: PathBudget, v: Int) -> PathBudget:
    var r = b
    r.max_total_curves = v
    return r


def budget_with_band(b: PathBudget, v: Int) -> PathBudget:
    var r = b
    r.max_curves_per_band = v
    return r


def budget_with_area(b: PathBudget, v: Float32) -> PathBudget:
    var r = b
    r.max_projected_area_px = v
    return r


def budget_with_record(b: PathBudget, v: Int) -> PathBudget:
    var r = b
    r.max_record_texels = v
    return r


def budget_with_headroom(b: PathBudget, v: Int) -> PathBudget:
    var r = b
    r.min_store_headroom_texels = v
    return r


def uniform1() -> DiagramPathTransform:
    return DiagramPathTransform.uniform(1.0)


def vertical_bars(count: Int, height: Float32) -> DiagramPathSpec:
    var cmds = List[PathCommand]()
    for i in range(count):
        var x0 = Float32(i) * 4.0
        var x1 = x0 + 2.0
        cmds.append(PathCommand.move_to(F2(x0, 0.0)))
        cmds.append(PathCommand.line_to(F2(x1, 0.0)))
        cmds.append(PathCommand.line_to(F2(x1, height)))
        cmds.append(PathCommand.line_to(F2(x0, height)))
        cmds.append(PathCommand.close())
    return DiagramPathSpec(cmds^)


def coincident_curves_in_one_band(count: Int) -> DiagramPathSpec:
    var cmds = List[PathCommand]()
    for i in range(count):
        var jitter = Float32(i) * 0.001
        cmds.append(PathCommand.move_to(F2(jitter, 0.0)))
        cmds.append(PathCommand.quad_to(F2(20.0 + jitter, 5.0), F2(10.0 + jitter, 10.0)))
        cmds.append(PathCommand.line_to(F2(jitter, 10.0)))
        cmds.append(PathCommand.close())
    return DiagramPathSpec(cmds^)


def ellipse_spec(r: Float32) -> DiagramPathSpec:
    return DiagramPathSpec.ellipse(F2(0.0, 0.0), r, r * 0.8)


def ellipse_compiled(r: Float32) raises -> CompiledDiagramPath:
    var c = compile_diagram_path(ellipse_spec(r), uniform1(), PathBudget.default())
    assert_equal(c.reason, FB_NONE)
    return c.compiled.copy()


def test_fresh_outline_store_keeps_zero_diagram_cache_overhead() raises:
    var store = DiagramOutline()
    assert_false(store.store.has_records())
    assert_equal(Int(store.store.rows()), 0)
    assert_equal(store.diagrams.len(), 0)
    assert_equal(store.diagrams.bytes(), 0)
    assert_equal(store.diagrams.gauge_bytes(), 0)


def test_simple_closed_monochrome_shapes_compile_within_band_budget_and_shade_accurately() raises:
    var store = DiagramOutline()
    var budget = PathBudget.default()
    var shapes = List[Tuple[String, DiagramPathSpec]]()
    shapes.append(("circle", DiagramPathSpec.ellipse(F2(0.0, 0.0), 24.0, 24.0)))
    shapes.append(("rounded", DiagramPathSpec.rounded_rect(F4(-40.0, -20.0, 80.0, 40.0), 10.0)))
    shapes.append(("stadium", DiagramPathSpec.rounded_rect(F4(-50.0, -20.0, 100.0, 40.0), 20.0)))
    var diamond_pts: List[F2] = [F2(0.0, -20.0), F2(40.0, 0.0), F2(0.0, 20.0), F2(-40.0, 0.0)]
    shapes.append(("diamond", DiagramPathSpec.polygon(diamond_pts)))

    for entry in shapes:
        var name = entry[0]
        var spec = entry[1].copy()
        var res = store.resolve_diagram_path(spec, uniform1(), budget)
        assert_true(res.analytic, name + " should select AnalyticFill")
        assert_equal(res.choice().reason, FB_NONE)
        assert_true(res.stats.band_count >= 1)
        assert_true(res.stats.total_curves <= budget.max_total_curves)
        assert_true(res.stats.max_curves_in_band <= budget.max_curves_per_band, name + ": band curves")
        assert_true(res.stats.texel_count <= 65535)

        var head = store.store.texel(Int(res.record))
        assert_equal(Int(head[0]) - Int(res.record), 1)
        assert_equal(Int(head[1]), res.stats.band_count)

        for zi in range(2):
            var zoom: Float32 = 1.0 if zi == 0 else 4.0
            var inside = coverage(store.store, res.record, 0, F2(0.0, 0.0), zoom, 0.0, 0.5)
            var outside = coverage(store.store, res.record, 0, F2(200.0 * zoom, 0.0), zoom, 0.0, 0.5)
            assert_true(abs(inside - 1.0) < 1.0e-4, name + " center coverage")
            assert_true(outside <= 1.0e-4, name + " exterior coverage")

    var ring = DiagramPathSpec(List[PathCommand]([
        PathCommand.move_to(F2(-20.0, -20.0)),
        PathCommand.line_to(F2(20.0, -20.0)),
        PathCommand.line_to(F2(20.0, 20.0)),
        PathCommand.line_to(F2(-20.0, 20.0)),
        PathCommand.close(),
        PathCommand.move_to(F2(-8.0, -8.0)),
        PathCommand.line_to(F2(-8.0, 8.0)),
        PathCommand.line_to(F2(8.0, 8.0)),
        PathCommand.line_to(F2(8.0, -8.0)),
        PathCommand.close(),
    ]))
    var ring_res = store.resolve_diagram_path(ring, DiagramPathTransform.uniform(2.0), budget)
    assert_true(ring_res.analytic, "disjoint hole under NonZero must select AnalyticFill")
    assert_true(coverage(store.store, ring_res.record, 0, F2(0.0, 0.0), 2.0, 0.0, 0.5) <= 1.0e-4)
    assert_true(abs(coverage(store.store, ring_res.record, 0, F2(28.0, 0.0), 2.0, 0.0, 0.5) - 1.0) < 1.0e-4)


def test_concentrated_path_adversaries_fall_back_before_draw_without_truncation() raises:
    var store = DiagramOutline()
    var budget = budget_with_area(budget_with_band(budget_with_total(PathBudget.default(), 512), 24), 10000000.0)

    var grating = vertical_bars(120, 40.0)
    var choice = store.resolve_diagram_path(grating, uniform1(), budget).choice()
    assert_equal(choice.reason, FB_BAND_CURVE_BUDGET)
    assert_false(store.store.has_records(), "rejected grating must not upload any outline texels")
    assert_true(store.diagrams.is_empty())

    var coincident = coincident_curves_in_one_band(150)
    var choice2 = store.resolve_diagram_path(coincident, uniform1(), budget).choice()
    assert_equal(choice2.reason, FB_BAND_CURVE_BUDGET)
    assert_false(store.store.has_records(), "rejected coincident adversary must not upload texels")


def test_unsupported_constructs_and_budgets_return_typed_fallback_reasons() raises:
    var store = DiagramOutline()
    var budget = PathBudget.default()
    var uniform = uniform1()
    var circle = DiagramPathSpec.ellipse(F2(0.0, 0.0), 20.0, 20.0)

    assert_equal(store.resolve_diagram_path(circle.with_fill_rule(FillRule.EvenOdd), uniform, budget).choice().reason, FB_UNSUPPORTED_FILL_RULE)
    assert_equal(store.resolve_diagram_path(circle.with_stroked(True), uniform, budget).choice().reason, FB_STROKED_PATH)
    assert_equal(store.resolve_diagram_path(circle.with_paint_kind(PAINT_GRADIENT), uniform, budget).choice().reason, FB_UNSUPPORTED_PAINT)
    assert_equal(store.resolve_diagram_path(circle.with_clip_or_mask(True), uniform, budget).choice().reason, FB_UNSUPPORTED_CLIP_OR_MASK)
    assert_equal(store.resolve_diagram_path(circle.with_anti_alias(False), uniform, budget).choice().reason, FB_ALIASED_FILL_REQUESTED)

    var open_spec = DiagramPathSpec(List[PathCommand]([
        PathCommand.move_to(F2(0.0, 0.0)),
        PathCommand.line_to(F2(20.0, 0.0)),
        PathCommand.line_to(F2(20.0, 20.0)),
    ]))
    assert_equal(store.resolve_diagram_path(open_spec, uniform, budget).choice().reason, FB_OPEN_CONTOUR)

    assert_equal(
        store.resolve_diagram_path(circle, DiagramPathTransform.from_scale_and_turn(1.0, 1.5, False), budget).choice().reason,
        FB_NON_UNIFORM_OR_PROJECTIVE,
    )
    assert_equal(
        store.resolve_diagram_path(circle, DiagramPathTransform.from_scale_and_turn(1.0, 1.0, True), budget).choice().reason,
        FB_NON_UNIFORM_OR_PROJECTIVE,
    )
    assert_equal(
        store.resolve_diagram_path(circle, DiagramPathTransform.projective(), budget).choice().reason,
        FB_NON_UNIFORM_OR_PROJECTIVE,
    )

    var tight_total = budget_with_total(budget, 3)
    var diamond_pts: List[F2] = [F2(0.0, -10.0), F2(10.0, 0.0), F2(0.0, 10.0), F2(-10.0, 0.0)]
    var diamond = DiagramPathSpec.polygon(diamond_pts)
    assert_equal(store.resolve_diagram_path(diamond, uniform, tight_total).choice().reason, FB_TOTAL_CURVE_BUDGET)

    assert_equal(
        store.resolve_diagram_path(circle, DiagramPathTransform.uniform(20.0), budget).choice().reason,
        FB_PROJECTED_AREA_BUDGET,
    )

    var bow_pts: List[F2] = [F2(0.0, 0.0), F2(20.0, 20.0), F2(20.0, 0.0), F2(0.0, 20.0)]
    var bowtie = DiagramPathSpec.polygon(bow_pts)
    assert_equal(store.resolve_diagram_path(bowtie, uniform, budget).choice().reason, FB_SELF_INTERSECTING)
    var hour_pts: List[F2] = [
        F2(0.0, 0.0), F2(20.0, 0.0), F2(10.0, 10.0), F2(20.0, 20.0), F2(0.0, 20.0), F2(10.0, 10.0),
    ]
    var hourglass = DiagramPathSpec.polygon(hour_pts)
    assert_equal(store.resolve_diagram_path(hourglass, uniform, budget).choice().reason, FB_SELF_INTERSECTING)

    var huge_budget = budget_with_area(budget_with_record(budget_with_band(budget_with_total(PathBudget.default(), 600), 600), 1000000), 100000000.0)
    var bars_300 = vertical_bars(300, 100.0)
    assert_equal(compile_diagram_path(bars_300, uniform, huge_budget).reason, FB_RECORD_OFFSET_OVERFLOW)

    var tiny_record = budget_with_record(budget, 4)
    assert_equal(compile_diagram_path(circle, uniform, tiny_record).reason, FB_RECORD_OFFSET_OVERFLOW)

    store.store.set_support(OutlineSupport.Unavailable)
    assert_equal(store.resolve_diagram_path(circle, uniform, budget).choice().reason, FB_OUTLINES_UNAVAILABLE)
    assert_false(store.store.has_records())


def test_outline_store_headroom_exhaustion_falls_back_without_resetting_glyphs() raises:
    var store = DiagramOutline()
    store.store.limit_rows(UInt32(4))
    var circle = DiagramPathSpec.ellipse(F2(0.0, 0.0), 16.0, 16.0)

    var choice = store.resolve_diagram_path(circle, uniform1(), PathBudget.default()).choice()
    assert_equal(choice.reason, FB_OUTLINE_STORE_CAPACITY)
    assert_false(store.store.has_records())
    assert_false(store.begin_frame(False), "diagram headroom rejection must not trigger store overflow reset")

    var low_reserve = budget_with_headroom(PathBudget.default(), 0)
    var first = store.resolve_diagram_path(circle, uniform1(), low_reserve)
    assert_true(first.analytic, "expected analytic upload")
    assert_equal(store.diagrams.misses(), 2)
    assert_equal(store.diagrams.hits(), 0)

    var zoomed = store.resolve_diagram_path(circle, DiagramPathTransform.uniform(3.0), low_reserve)
    assert_true(zoomed.analytic, "expected cached analytic hit")
    assert_equal(Int(first.record), Int(zoomed.record))
    assert_equal(store.diagrams.hits(), 1)

    var strict = budget_with_band(low_reserve, 2)
    assert_equal(
        store.resolve_diagram_path(circle, uniform1(), strict).choice().reason,
        FB_BAND_CURVE_BUDGET,
    )

    var wide_store = DiagramOutline()
    wide_store.store.limit_rows(UInt32(2))
    var up = wide_store.resolve_diagram_path(circle, uniform1(), low_reserve)
    assert_true(up.analytic, "expected analytic upload in wide_store")
    var g0 = Int(wide_store.store.generation)
    for i in range(400):
        var values = SIMD[DType.float64, 16](Float64(i))
        _ = wide_store.store.hint(values)
    assert_true(len(wide_store.store.used_texels()) > WIDTH)
    wide_store.store.limit_rows(UInt32(1))
    assert_true(wide_store.begin_frame(False))
    assert_equal(Int(wide_store.store.generation), g0 + 1)
    var hits_before = wide_store.diagrams.hits()
    var reuploaded = wide_store.resolve_diagram_path(circle, uniform1(), low_reserve)
    assert_true(reuploaded.analytic, "re-upload must succeed")
    assert_equal(wide_store.diagrams.hits(), hits_before + 1, "re-upload reuses cached compiled texels")


def test_cache_respects_entry_and_byte_caps_evicts_lru_and_tracks_gauge() raises:
    var cache = DiagramPathCache(3, 1024 * 1024)
    var s1 = ellipse_spec(10.0)
    var s2 = ellipse_spec(12.0)
    var s3 = ellipse_spec(14.0)
    var s4 = ellipse_spec(16.0)
    assert_true(cache.insert_compiled(s1, ellipse_compiled(10.0)))
    assert_true(cache.insert_compiled(s2, ellipse_compiled(12.0)))
    assert_true(cache.insert_compiled(s3, ellipse_compiled(14.0)))
    assert_equal(cache.len(), 3)
    assert_true(cache.lookup_compiled_index(s1) >= 0)
    assert_true(cache.insert_compiled(s4, ellipse_compiled(16.0)))
    assert_equal(cache.len(), 3)
    assert_equal(cache.evictions(), 1)
    assert_true(cache.contains(s1))
    assert_false(cache.contains(s2), "least-recently-used entry must be evicted first")
    assert_true(cache.contains(s3))
    assert_true(cache.contains(s4))
    assert_true(cache.gauge_bytes() >= cache.bytes())

    var single_bytes = cache.bytes() // 3 + 128
    cache.set_limits(64, single_bytes * 2)
    assert_true(cache.bytes() <= cache.max_bytes())
    assert_true(cache.len() <= 2)

    var tiny = DiagramPathCache(8, 32)
    assert_false(tiny.insert_compiled(ellipse_spec(20.0), ellipse_compiled(20.0)))
    assert_equal(tiny.len(), 0)
    assert_equal(tiny.bytes(), 0)

    cache.release()
    assert_equal(cache.len(), 0)
    assert_equal(cache.bytes(), 0)
    assert_equal(cache.gauge_bytes(), 0)
    cache.trim_unused()
    assert_equal(cache.gauge_bytes(), 0)


def test_classify_diagram_path_matches_store_headroom_without_mutation() raises:
    var store = DiagramOutline()
    var circle = DiagramPathSpec.ellipse(F2(0.0, 0.0), 15.0, 15.0)
    var uniform = uniform1()

    assert_equal(store.classify(circle, uniform, PathBudget.default()).reason, FB_NONE)
    assert_false(store.store.has_records(), "classify must be read-only")

    store.store.limit_rows(UInt32(1))
    assert_equal(store.classify(circle, uniform, PathBudget.default()).reason, FB_OUTLINE_STORE_CAPACITY)
    assert_equal(classify_diagram_path(circle, uniform, PathBudget.default()).reason, FB_NONE)


def test_concave_bow_rect_with_tangent_cusp_is_not_false_positive_self_intersection() raises:
    var k: Float32 = 0.5522848
    var w: Float32 = 100.0
    var h: Float32 = 40.0
    var rx = h * 0.25
    var ry = h * 0.5
    var cy = h * 0.5
    var bow = DiagramPathSpec(List[PathCommand]([
        PathCommand.move_to(F2(w, 0.0)),
        PathCommand.cubic_to(F2(w - rx * k, 0.0), F2(w - rx, cy - ry * k), F2(w - rx, cy)),
        PathCommand.cubic_to(F2(w - rx, cy + ry * k), F2(w - rx * k, h), F2(w, h)),
        PathCommand.line_to(F2(rx, h)),
        PathCommand.cubic_to(F2(rx - rx * k, h), F2(0.0, cy + ry * k), F2(0.0, cy)),
        PathCommand.cubic_to(F2(0.0, cy - ry * k), F2(rx - rx * k, 0.0), F2(rx, 0.0)),
        PathCommand.close(),
    ]))
    var compiled = compile_diagram_path(bow, DiagramPathTransform.uniform(1.0), PathBudget.default())
    assert_equal(compiled.reason, FB_NONE, "BowRect must compile cleanly")


def test_three_hundred_distinct_paths_across_thousand_frames_stay_bounded_without_reupload() raises:
    var store = DiagramOutline()
    var budget = PathBudget.default()
    var uniform = uniform1()
    # Exceed the 256-entry compiled CPU LRU so every frame cycles past LRU capacity.
    var specs = List[DiagramPathSpec]()
    for i in range(300):
        var r = 8.0 + Float32(i) * 0.25
        specs.append(DiagramPathSpec.rounded_rect(F4(0.0, 0.0, r * 2.0, 20.0 + Float32(i % 7)), 4.0))

    for spec in specs:
        assert_true(store.resolve_diagram_path(spec, uniform, budget).analytic)
    var used_after_frame_1 = len(store.store.used_texels())
    var diagram_texels_frame_1 = store.diagram_texels_used
    assert_true(used_after_frame_1 > 1)
    assert_equal(store.diagrams.len(), DEFAULT_DIAGRAM_CACHE_MAX_ENTRIES)
    assert_equal(store.diagrams.resident_len(), 300)
    assert_true(store.diagrams.evictions() >= 44)

    for _ in range(1, 1000):
        for spec in specs:
            assert_true(store.resolve_diagram_path(spec, uniform, budget).analytic)
    assert_equal(
        len(store.store.used_texels()),
        used_after_frame_1,
        "LRU eviction must not re-upload duplicate texels across 1,000 frames",
    )
    assert_equal(store.diagram_texels_used, diagram_texels_frame_1)
    assert_true(store.diagram_texels_used <= store.max_diagram_texels)
    assert_false(store.begin_frame(False), "bounded diagram drawing must not set store.full")


def test_uncacheable_entries_and_diagram_texel_cap_never_upload_orphaned_texels() raises:
    var circle = DiagramPathSpec.ellipse(F2(0.0, 0.0), 16.0, 16.0)
    var uniform = uniform1()
    var budget = PathBudget.default()

    # Zero-entry cache rejects BEFORE pushing texels.
    var zero_cap = DiagramOutline()
    zero_cap.diagrams.set_limits(0, 0)
    for _ in range(16):
        assert_equal(
            zero_cap.resolve_diagram_path(circle, uniform, budget).choice().reason,
            FB_OUTLINE_STORE_CAPACITY,
        )
    assert_false(zero_cap.store.has_records())
    assert_equal(len(zero_cap.store.used_texels()), 0)
    assert_equal(zero_cap.diagram_texels_used, 0)

    # Byte cap smaller than one record rejects BEFORE pushing texels.
    var tiny_bytes = DiagramOutline()
    tiny_bytes.diagrams.set_limits(32, 32)
    assert_equal(classify_diagram_path(circle, uniform, budget).reason, FB_NONE)
    assert_equal(tiny_bytes.classify(circle, uniform, budget).reason, FB_OUTLINE_STORE_CAPACITY)
    assert_equal(
        tiny_bytes.resolve_diagram_path(circle, uniform, budget).choice().reason,
        FB_OUTLINE_STORE_CAPACITY,
    )
    assert_false(tiny_bytes.store.has_records())
    assert_equal(tiny_bytes.diagram_texels_used, 0)

    # Per-generation diagram texel ceiling protects the glyph outline store.
    var capped = DiagramOutline()
    capped.set_max_diagram_texels(120)
    var analytic_count = 0
    var fallback_count = 0
    for i in range(40):
        var s = DiagramPathSpec.ellipse(F2(0.0, 0.0), 10.0 + Float32(i) * 0.3, 12.0)
        var r = capped.resolve_diagram_path(s, uniform, budget)
        if r.analytic:
            analytic_count += 1
        else:
            assert_equal(r.reason, FB_OUTLINE_STORE_CAPACITY)
            fallback_count += 1
    assert_true(analytic_count >= 1 and fallback_count >= 1)
    assert_true(capped.diagram_texels_used <= 120)
    assert_true(len(capped.store.used_texels()) <= 121)
    assert_false(capped.begin_frame(False), "diagram texel cap must not trigger glyph reset")


def test_negative_rejection_cache_skips_recompilation_and_raw_command_cap_bounds_degenerate_floods() raises:
    var store = DiagramOutline()
    var uniform = uniform1()
    var budget = PathBudget.default()

    # Self-intersecting bowtie is cached negatively without growing positive entries or texels.
    var bow_pts: List[F2] = [F2(0.0, 0.0), F2(20.0, 20.0), F2(20.0, 0.0), F2(0.0, 20.0)]
    var bowtie = DiagramPathSpec.polygon(bow_pts)
    assert_equal(store.resolve_diagram_path(bowtie, uniform, budget).choice().reason, FB_SELF_INTERSECTING)
    var misses_after_first = store.diagrams.misses()
    assert_equal(store.diagrams.rejected_len(), 1)
    assert_equal(store.resolve_diagram_path(bowtie, uniform, budget).choice().reason, FB_SELF_INTERSECTING)
    assert_equal(store.diagrams.misses(), misses_after_first)
    assert_equal(store.diagrams.negative_hits(), 1)

    # Budget-bound rejection hits on the same budget, recompiles and succeeds when budget widens.
    var grating = vertical_bars(20, 40.0)  # 40 vertical curves in every band.
    var tight = budget_with_band(budget_with_total(budget, 256), 16)
    assert_equal(store.resolve_diagram_path(grating, uniform, tight).choice().reason, FB_BAND_CURVE_BUDGET)
    var neg_before = store.diagrams.negative_hits()
    assert_equal(store.resolve_diagram_path(grating, uniform, tight).choice().reason, FB_BAND_CURVE_BUDGET)
    assert_equal(store.diagrams.negative_hits(), neg_before + 1)

    var wide = budget_with_band(budget_with_total(budget, 256), 64)
    assert_true(store.resolve_diagram_path(grating, uniform, wide).analytic)

    # Zero-length/degenerate command flood exceeds the hard 4,096 raw command cap even with a huge budget.
    var flood = List[PathCommand]()
    flood.append(PathCommand.move_to(F2(0.0, 0.0)))
    for _ in range(5000):
        flood.append(PathCommand.line_to(F2(0.0, 0.0)))
    flood.append(PathCommand.line_to(F2(10.0, 0.0)))
    flood.append(PathCommand.line_to(F2(10.0, 10.0)))
    flood.append(PathCommand.close())
    var huge = budget_with_total(budget, 100000)
    assert_equal(compile_diagram_path(DiagramPathSpec(flood^), uniform, huge).reason, FB_TOTAL_CURVE_BUDGET)

    # Release clears the negative cache, residency and accounted bytes.
    store.diagrams.release()
    assert_equal(store.diagrams.rejected_len(), 0)
    assert_equal(store.diagrams.resident_len(), 0)
    assert_equal(store.diagrams.gauge_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
