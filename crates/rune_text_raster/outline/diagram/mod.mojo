# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/diagram.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded analytic path compilation, sweep-and-prune self-intersection guard, negative rejection
cache and LRU geometry cache for opt-in diagram fills drawn through the unmodified Windfoil
box-coverage outline ABI.

Deviations (correctness-only rule):
- Upstream adds the diagram caches as fields of `OutlineStore` (`outline/store.rs`). In this port
  `OutlineStore` (`outline/store/mod.mojo`) has no such fields, and that file is not owned by this
  step. `DiagramOutline` holds an `OutlineStore` next to a `DiagramPathCache` and the per-
  generation diagram texel count, and carries the same `resolve_diagram_path` / `begin_frame`
  logic as upstream's store methods.
- `OutlineStore`'s `support`, `generation`, `texels`, `used` and `dirty` fields are read and
  written directly here, as upstream's store methods do. Gauges are not ported (see
  `atlas/cache_gauge.mojo`).
- Geometry keying, the entries/residents/rejected tables and their eviction live in
  `diagram/entries.mojo`.
"""
from std.math import isfinite
from rune_paint.atlas import OutlineSupport
from rune_shape.shape_diagram import (
    DiagramPathSpec, DiagramPathTransform, PathBudget, PathCommand, PathBackendChoice,
    CMD_MOVE as SHAPE_MOVE, CMD_LINE as SHAPE_LINE, CMD_QUAD as SHAPE_QUAD,
    CMD_CUBIC as SHAPE_CUBIC, CMD_CLOSE as SHAPE_CLOSE,
    FB_NONE, FB_OUTLINES_UNAVAILABLE, FB_OUTLINE_STORE_CAPACITY, FB_TOTAL_CURVE_BUDGET,
    FB_BAND_CURVE_BUDGET, FB_RECORD_OFFSET_OVERFLOW, FB_PROJECTED_AREA_BUDGET,
)
from rune_svg.geom import Command, Point, CMD_MOVE_TO, CMD_LINE_TO, CMD_QUAD_TO, CMD_CURVE_TO, CMD_CLOSE
from rune_text_raster.outline.build.mod import Texel, V4
from rune_text_raster.outline.build.bounded import build_bounded_closed
from rune_text_raster.outline.store.mod import OutlineStore
from rune_text_raster.outline.store.backing import push_texels
from rune_text_raster.outline.diagram.entries import (
    DEFAULT_DIAGRAM_CACHE_MAX_ENTRIES, DEFAULT_DIAGRAM_CACHE_MAX_BYTES,
    DEFAULT_MAX_DIAGRAM_STORE_TEXELS, DiagramBuildStats, CompiledDiagramPath, DiagramPathCache,
)

comptime F2 = SIMD[DType.float32, 2]


@fieldwise_init
struct ResolvedAnalyticPath(Copyable, ImplicitlyCopyable):
    """A compiled diagram path resident in the outline store for the active frame."""
    var record: UInt32
    var bbox: V4
    var scale: Float32
    var stats: DiagramBuildStats


@fieldwise_init
struct DiagramPathResolution(Copyable, ImplicitlyCopyable):
    """Outcome of resolving a `DiagramPathSpec`: `analytic` true carries `record`, `bbox`,
    `scale` and `stats`; otherwise `reason` is the fallback code."""
    var analytic: Bool
    var record: UInt32
    var bbox: V4
    var scale: Float32
    var stats: DiagramBuildStats
    var reason: Int

    @staticmethod
    def fallback(reason: Int) -> DiagramPathResolution:
        return DiagramPathResolution(False, 0, V4(0.0), 0.0, DiagramBuildStats(0, 0, 0, 0), reason)

    @staticmethod
    def resident(res: ResolvedAnalyticPath) -> DiagramPathResolution:
        return DiagramPathResolution(True, res.record, res.bbox, res.scale, res.stats, FB_NONE)

    def choice(self) -> PathBackendChoice:
        """The backend choice: AnalyticFill, or FallbackTriangulated with the reason."""
        if self.analytic:
            return PathBackendChoice(FB_NONE)
        return PathBackendChoice(self.reason)


@fieldwise_init
struct CompileResult(Copyable, Movable):
    """`Result<CompiledDiagramPath, PathFallbackReason>`: `reason == FB_NONE` is Ok."""
    var reason: Int
    var compiled: CompiledDiagramPath


def _empty_compiled() -> CompiledDiagramPath:
    return CompiledDiagramPath(List[Texel](), V4(0.0), DiagramBuildStats(0, 0, 0, 0))


def check_compiled_budget(stats: DiagramBuildStats, bbox: V4, scale: Float32, budget: PathBudget) -> Int:
    """Checks `stats` and the tight `bbox` at `scale` against `budget`; FB_NONE when within."""
    if stats.total_curves > budget.max_total_curves:
        return FB_TOTAL_CURVE_BUDGET
    if stats.max_curves_in_band > budget.max_curves_per_band:
        return FB_BAND_CURVE_BUDGET
    if stats.texel_count > budget.effective_max_record_texels():
        return FB_RECORD_OFFSET_OVERFLOW
    var area_px = DiagramPathSpec.projected_quad_area_px(bbox, scale)
    if (
        not isfinite(area_px) or not isfinite(budget.max_projected_area_px)
        or area_px > budget.max_projected_area_px
    ):
        return FB_PROJECTED_AREA_BUDGET
    return FB_NONE


def _yup(p: F2) -> Point:
    return Point(p[0], -p[1])


def _to_outline_yup(cmd: PathCommand) -> Command:
    """Converts a shape command to the y-up outline command the builder reads."""
    var zero = Point(0.0, 0.0)
    if cmd.kind == SHAPE_MOVE:
        return Command(CMD_MOVE_TO, _yup(cmd.p0), zero, zero)
    if cmd.kind == SHAPE_LINE:
        return Command(CMD_LINE_TO, _yup(cmd.p0), zero, zero)
    if cmd.kind == SHAPE_QUAD:
        return Command(CMD_QUAD_TO, _yup(cmd.p0), _yup(cmd.p1), zero)
    if cmd.kind == SHAPE_CUBIC:
        return Command(CMD_CURVE_TO, _yup(cmd.p0), _yup(cmd.p1), _yup(cmd.p2))
    return Command(CMD_CLOSE, zero, zero, zero)


def compile_diagram_path_with_scale(spec: DiagramPathSpec, scale: Float32, budget: PathBudget) -> CompileResult:
    """Compiles `spec` once `scale` has passed `classify_preflight`."""
    var cmds = List[Command]()
    for i in range(len(spec.commands)):
        cmds.append(_to_outline_yup(spec.commands[i]))
    var out = build_bounded_closed(cmds, Float64(spec.tolerance), scale, budget)
    if out.reason != FB_NONE:
        return CompileResult(out.reason, _empty_compiled())
    var stats = DiagramBuildStats(out.band_count, out.total_curves, out.max_curves_in_band, out.texel_count)
    var bbox = out.built.bbox
    var budget_check = check_compiled_budget(stats, bbox, scale, budget)
    if budget_check != FB_NONE:
        return CompileResult(budget_check, _empty_compiled())
    return CompileResult(FB_NONE, CompiledDiagramPath(out.built.texels.copy(), bbox, stats))


def compile_diagram_path(spec: DiagramPathSpec, transform: DiagramPathTransform, budget: PathBudget) -> CompileResult:
    """Validates and compiles `spec` into a bounded quadratic outline record without mutating any
    store or cache."""
    var pre = spec.classify_preflight(transform, budget)
    if pre.reason != FB_NONE:
        return CompileResult(pre.reason, _empty_compiled())
    return compile_diagram_path_with_scale(spec, pre.scale, budget)


def classify_diagram_path(spec: DiagramPathSpec, transform: DiagramPathTransform, budget: PathBudget) -> PathBackendChoice:
    """Classifies `spec` with no store: AnalyticFill when it compiles, else the fallback reason."""
    var cr = compile_diagram_path(spec, transform, budget)
    return PathBackendChoice(cr.reason)


struct DiagramOutline(Movable):
    """An outline store with its diagram path caches (upstream's diagram fields of `OutlineStore`)."""
    var store: OutlineStore
    var diagrams: DiagramPathCache
    var diagram_texels_used: Int
    var max_diagram_texels: Int

    def __init__(out self):
        """`OutlineStore::default()` with the diagram caches at their defaults."""
        self.store = OutlineStore()
        self.diagrams = DiagramPathCache(DEFAULT_DIAGRAM_CACHE_MAX_ENTRIES, DEFAULT_DIAGRAM_CACHE_MAX_BYTES)
        self.diagram_texels_used = 0
        self.max_diagram_texels = DEFAULT_MAX_DIAGRAM_STORE_TEXELS

    def has_diagram_texel_budget(self, needed_texels: Int) -> Bool:
        return self.diagram_texels_used + needed_texels <= self.max_diagram_texels

    def set_max_diagram_texels(mut self, limit: Int):
        self.max_diagram_texels = limit

    def begin_frame(mut self, pinned: Bool) -> Bool:
        """The store's `begin_frame`, which also drops diagram texel accounting and residency
        (both refer to the generation that just ended)."""
        var did = self.store.begin_frame(pinned)
        if did:
            self.diagram_texels_used = 0
            self.diagrams.clear_residents()
        return did

    def classify(self, spec: DiagramPathSpec, transform: DiagramPathTransform, budget: PathBudget) -> PathBackendChoice:
        """Classifies `spec` against this store's headroom without mutating it or the caches."""
        if self.store.support == OutlineSupport.Unavailable:
            return PathBackendChoice(FB_OUTLINES_UNAVAILABLE)
        var cr = compile_diagram_path(spec, transform, budget)
        if cr.reason != FB_NONE:
            return PathBackendChoice(cr.reason)
        var need = cr.compiled.stats.texel_count
        var already = self.diagrams.resident_record(spec, Int(self.store.generation))
        if not already:
            if (
                not self.diagrams.can_cache(spec, cr.compiled)
                or not self.diagrams.can_track_resident(spec)
                or not self.has_diagram_texel_budget(need)
                or not self.store.has_headroom(need, budget.min_store_headroom_texels)
            ):
                return PathBackendChoice(FB_OUTLINE_STORE_CAPACITY)
        return PathBackendChoice(FB_NONE)

    def _push(mut self, texels: List[Texel], reserve: Int) -> Int:
        """Appends a relative record into the store without setting `full`; -1 when it does not fit."""
        return push_texels(
            self.store.backing, self.store.texels, self.store.texel_base, self.store.used,
            self.store.dirty, self.store.max_rows, texels, True, reserve,
        )

    def resolve_diagram_path(
        mut self, spec: DiagramPathSpec, transform: DiagramPathTransform, budget: PathBudget,
    ) -> DiagramPathResolution:
        """Resolves an opt-in diagram path against `transform`, `budget` and store headroom.

        Current-generation residency is checked apart from the compiled-texel CPU LRU, so LRU
        eviction never re-uploads duplicate records. Cacheability, residency capacity and the
        per-generation texel cap are all checked before anything is pushed, and `store.full` is
        never set, so diagram paths cannot evict live glyph outlines."""
        if self.store.support == OutlineSupport.Unavailable:
            return DiagramPathResolution.fallback(FB_OUTLINES_UNAVAILABLE)
        var pre = spec.classify_preflight(transform, budget)
        if pre.reason != FB_NONE:
            return DiagramPathResolution.fallback(pre.reason)
        var scale = pre.scale
        var generation = Int(self.store.generation)

        var hit = self.diagrams.lookup_resident(spec, generation)
        if hit:
            var h = hit.value().copy()
            var cb = check_compiled_budget(h.stats, h.bbox, scale, budget)
            if cb != FB_NONE:
                return DiagramPathResolution.fallback(cb)
            return DiagramPathResolution.resident(ResolvedAnalyticPath(h.record, h.bbox, scale, h.stats))

        var rejected = self.diagrams.lookup_rejected(spec, budget)
        if rejected:
            return DiagramPathResolution.fallback(rejected.value())

        var can_track = self.diagrams.can_track_resident(spec)
        var idx = self.diagrams.lookup_compiled_index(spec)
        if idx >= 0:
            var bbox = self.diagrams.entries[idx].bbox
            var stats = self.diagrams.entries[idx].stats
            var cb = check_compiled_budget(stats, bbox, scale, budget)
            if cb != FB_NONE:
                return DiagramPathResolution.fallback(cb)
            var texels = self.diagrams.entries[idx].texels.copy()
            var needed = len(texels)
            if not can_track or not self.has_diagram_texel_budget(needed):
                return DiagramPathResolution.fallback(FB_OUTLINE_STORE_CAPACITY)
            var at = self._push(texels, budget.min_store_headroom_texels)
            if at < 0:
                return DiagramPathResolution.fallback(FB_OUTLINE_STORE_CAPACITY)
            self.diagram_texels_used += needed
            self.diagrams.record_resident(spec, generation, UInt32(at), bbox, stats)
            return DiagramPathResolution.resident(ResolvedAnalyticPath(UInt32(at), bbox, scale, stats))

        if not can_track or self.diagrams.cap_entries == 0 or self.diagram_texels_used >= self.max_diagram_texels:
            return DiagramPathResolution.fallback(FB_OUTLINE_STORE_CAPACITY)
        self.diagrams.note_miss()
        var cr = compile_diagram_path_with_scale(spec, scale, budget)
        if cr.reason != FB_NONE:
            self.diagrams.insert_rejected(spec, cr.reason, budget)
            return DiagramPathResolution.fallback(cr.reason)
        var compiled = cr.compiled.copy()
        var needed_new = len(compiled.texels)
        if not self.diagrams.can_cache(spec, compiled) or not self.has_diagram_texel_budget(needed_new):
            return DiagramPathResolution.fallback(FB_OUTLINE_STORE_CAPACITY)
        var at_new = self._push(compiled.texels, budget.min_store_headroom_texels)
        if at_new < 0:
            return DiagramPathResolution.fallback(FB_OUTLINE_STORE_CAPACITY)
        self.diagram_texels_used += needed_new
        var bbox_new = compiled.bbox
        var stats_new = compiled.stats
        self.diagrams.insert_compiled_and_resident(spec, compiled^, generation, UInt32(at_new))
        return DiagramPathResolution.resident(ResolvedAnalyticPath(UInt32(at_new), bbox_new, scale, stats_new))
