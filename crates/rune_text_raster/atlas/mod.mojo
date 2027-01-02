# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Paged glyph masks, atlas placement and GPU-fill residency bookkeeping."""

from std.collections import Dict, List, Optional
from rune_paint.atlas import ATLAS_SIZE, AtlasCpuResidency, Fill, OutlineBacking, QueuedFill, OUTLINE_MIN_ROWS
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.atlas.fill.mod import (
    CgHintPipeline,
    Residency,
    ResidencyEffect,
    ResidencyEvent,
    queued_fill,
)
from rune_text_raster.atlas.fill.outline_epoch import (
    OutlineEpochState,
    OutlineEpochEvent,
    OutlineEpochEffect,
    step_outline_epoch,
)
from rune_text_raster.shared.atlas_glyph import AtlasGlyph
from rune_text_raster.shared.atlas_page import AtlasPage
from rune_text_raster.shared.glyph_key import GlyphKey, GlyphMap
from rune_text_raster.shared.outline_epoch import push_fill
from rune_text_raster.shared.shelf import PageGenCounter, Shelf, Use
from rune_text_raster.shared.sparse import (
    DrainResult,
    RowBand,
    SparsePage,
    UploadRect,
    clamp_rows,
    ensure_rows,
    union_rows,
)
from rune_text_raster.outline.store.mod import OutlineStore
from rune_text_raster.shared.atlas_quad import IconKey
from rune_text_raster.atlas.trim import logical_page_residency, shrink_page_data


enum AtlasBacking(Copyable, Equatable, ImplicitlyCopyable):
    case Cpu
    case Gpu


union Rasterized(Copyable, ImplicitlyCopyable):
    """Outcome of rasterizing a glyph into an atlas."""

    case Placed(AtlasGlyph)
    case Empty()
    case Unplaced()


comptime MAX_STEADY_PAGES: Int = 4
comptime MAX_STEADY_PAGES_LCD: Int = 5
comptime MAX_OVERFLOW_PAGES: Int = 8
comptime MAX_BLANKS: Int = 2048
comptime MAX_EMPTY_ICONS: Int = 1024
comptime ATLAS_CPU_START_ROWS: Int = 128


def _next_revision(current: UInt64) -> UInt64:
    if current == UInt64.max:
        return 1
    return current + 1


def _sparse_bytes(page: SparsePage) -> Int:
    """Logical sparse storage bytes (List and Dict capacity is not observable in Mojo).
    """
    return (
        len(page.slab)
        + len(page.entries) * 32
        + len(page.pending) * 8
        + len(page.index) * 16
        + len(page.cpu_slots) * 24
    )


def _row_band(rows: Optional[Tuple[UInt32, UInt32]]) -> RowBand:
    if not rows:
        return RowBand(False, 0, 0)
    return RowBand(True, Int(rows.value()[0]), Int(rows.value()[1]))


def _optional_rows(rows: RowBand) -> Optional[Tuple[UInt32, UInt32]]:
    var clipped = clamp_rows(rows)
    if not clipped.present:
        return None
    return Optional[Tuple[UInt32, UInt32]](
        (UInt32(clipped.y0), UInt32(clipped.y1))
    )


def _union_optional_rows(
    a: Optional[Tuple[UInt32, UInt32]], b: Optional[Tuple[UInt32, UInt32]]
) -> Optional[Tuple[UInt32, UInt32]]:
    return _optional_rows(union_rows(_row_band(a), _row_band(b)))


@fieldwise_init
struct ColorGlyph(Copyable, ImplicitlyCopyable):
    """RGBA image placement and bearings for a cached colour glyph."""

    var index: UInt32
    var used: Bool
    var left: Int32
    var top: Int32
    var w: UInt32
    var h: UInt32


struct Atlas(Movable):
    """Shelf-packed grayscale glyph pages and their CPU/GPU residency state."""

    var data: List[UInt8]
    var dirty: Optional[Tuple[UInt32, UInt32]]
    var dirty_rect: Optional[Tuple[UInt32, UInt32, UInt32, UInt32]]
    var pages: List[AtlasPage]
    var shelf: Shelf
    var backing_value: AtlasBacking
    var sparse: SparsePage
    var page_gen_counter: PageGenCounter
    var page0_gen: UInt64
    var page0_rev: UInt64
    var page0_drained_rev: UInt64
    var resets_count: UInt64
    var rasterized_count: UInt64
    var missed_count: UInt64
    var missed_this_frame_value: Bool
    var clock_value: UInt64
    var page_clock_value: UInt64
    var upload_generation: UInt64
    var map: GlyphMap[Residency]
    var outline_fills: Bool
    var cg_hint_pipeline: CgHintPipeline
    var gpu_only_counts: List[UInt32]
    var gpu_mask_counts: List[UInt32]
    var pending_fill_total: UInt32
    var lcd: Bool
    var lcd_wanted: Bool
    var fills: List[List[GlyphKey]]
    var gpu_keys: List[List[GlyphKey]]
    var gpu_key_index: GlyphMap[UInt32]
    var icons: Dict[IconKey, Optional[AtlasGlyph]]
    var outline_epoch: OutlineEpochState
    var outlines: OutlineStore
    var gauge: CacheLease

    def __init__(out self):
        self.data = List[UInt8]()
        self.dirty = None
        self.dirty_rect = None
        self.pages = List[AtlasPage]()
        self.shelf = Shelf(1)
        self.backing_value = AtlasBacking.Cpu
        self.sparse = SparsePage()
        self.page_gen_counter = PageGenCounter()
        self.page0_gen = self.page_gen_counter.alloc()
        self.page0_rev = 0
        self.page0_drained_rev = 0
        self.resets_count = 0
        self.rasterized_count = 0
        self.missed_count = 0
        self.missed_this_frame_value = False
        self.clock_value = 1
        self.page_clock_value = 0
        self.upload_generation = 0
        self.map = GlyphMap[Residency]()
        self.outline_fills = False
        self.cg_hint_pipeline = CgHintPipeline.None_()
        self.gpu_only_counts = List[UInt32]()
        self.gpu_mask_counts = List[UInt32]()
        for _ in range(MAX_OVERFLOW_PAGES):
            self.gpu_only_counts.append(0)
            self.gpu_mask_counts.append(0)
        self.pending_fill_total = 0
        self.lcd = False
        self.lcd_wanted = False
        self.fills = List[List[GlyphKey]]()
        self.gpu_keys = List[List[GlyphKey]]()
        self.gpu_key_index = GlyphMap[UInt32]()
        self.icons = Dict[IconKey, Optional[AtlasGlyph]]()
        self.outline_epoch = OutlineEpochState.Empty()
        self.outlines = OutlineStore()
        self.gauge = CacheLease()

    @staticmethod
    def new() -> Atlas:
        return Atlas()

    @staticmethod
    def empty() -> Atlas:
        return Atlas()

    def backing(self) -> AtlasBacking:
        return self.backing_value

    def cpu_bytes(self) -> Int:
        """Logical retained byte count; Mojo Lists do not expose Rust Vec capacity.
        """
        var total = len(self.data) + _sparse_bytes(self.sparse)
        for page in self.pages:
            total += len(page.data) + _sparse_bytes(page.sparse)
        return total

    def has_sparse_masks(self, page: Int) -> Bool:
        if page == 0:
            return self.sparse.has_masks()
        if page > 0 and page - 1 < len(self.pages):
            return self.pages[page - 1].sparse.has_masks()
        return False

    def page_epoch(self, page: Int) -> UInt64:
        if page < 0 or page >= self.page_count():
            return 0
        return self.page_gen(page)

    def page_needs_full_resend(self, page: Int) -> Bool:
        if page == 0:
            return self.sparse.full_resend or self.sparse.resent_by_atlas
        if page > 0 and page - 1 < len(self.pages):
            var sparse = self.pages[page - 1].sparse
            return sparse.full_resend or sparse.resent_by_atlas
        return False

    def page_content_rev(self, page: Int) -> UInt64:
        if page == 0:
            return self.page0_rev
        if page > 0 and page - 1 < len(self.pages):
            return self.pages[page - 1].content_rev
        return 0

    def page_drained_rev(self, page: Int) -> UInt64:
        if page == 0:
            return self.page0_drained_rev
        if page > 0 and page - 1 < len(self.pages):
            return self.pages[page - 1].drained_rev
        return 0

    def page_has_pending_fills(self, page: Int) -> Bool:
        return (
            page >= 0 and page < len(self.fills) and len(self.fills[page]) > 0
        )

    def bump_page_rev(mut self, page: Int):
        if page == 0:
            self.page0_rev = _next_revision(self.page0_rev)
        elif page > 0 and page - 1 < len(self.pages):
            self.pages[page - 1].content_rev = _next_revision(
                self.pages[page - 1].content_rev
            )

    def maybe_mark_page_drained(mut self, page: Int):
        if self.page_needs_upload(page) or self.page_has_pending_fills(page):
            return
        if page == 0:
            self.page0_drained_rev = self.page0_rev
        elif page > 0 and page - 1 < len(self.pages):
            self.pages[page - 1].drained_rev = self.pages[page - 1].content_rev

    def page_needs_upload(self, page: Int) -> Bool:
        if page == 0:
            return Bool(self.dirty) or self.sparse.has_pending_work()
        if page > 0 and page - 1 < len(self.pages):
            return (
                Bool(self.pages[page - 1].dirty)
                or self.pages[page - 1].sparse.has_pending_work()
            )
        return False

    def ensure_page_rows(mut self, page: Int, need_rows: UInt32):
        if page == 0:
            ensure_rows(self.data, Int(need_rows))
        elif page > 0 and page - 1 < len(self.pages):
            ensure_rows(self.pages[page - 1].data, Int(need_rows))

    def set_backing(mut self, backing: AtlasBacking):
        if backing == AtlasBacking.Gpu:
            self.release_cpu_pages()
            return
        self.backing_value = AtlasBacking.Cpu
        for page in range(self.page_count()):
            self.merge_sparse_into_cpu_page(page)
        var outlines_reset = self.outlines.set_backing(OutlineBacking.Cpu)
        if outlines_reset or self.has_gpu_masks():
            self.forget_outline_masks()
            if not outlines_reset:
                self.outlines.bump_generation()

    def write_cpu_fill(
        mut self,
        page: Int,
        rect: Tuple[UInt32, UInt32, UInt32, UInt32],
        mask: List[UInt8],
    ):
        """Write a CPU-rendered mask into a flat page or GPU-backed sparse storage.
        """
        var x = rect[0]
        var y = rect[1]
        var w = rect[2]
        var h = rect[3]
        if (
            w == 0
            or h == 0
            or x == 0
            or y == 0
            or x + w + 1 > ATLAS_SIZE
            or y + h + 1 > ATLAS_SIZE
            or UInt64(w) * UInt64(h) > UInt64(len(mask))
        ):
            return
        var use_sparse = False
        if self.backing_value == AtlasBacking.Gpu:
            if page == 0:
                use_sparse = (
                    len(self.data) == 0 and not self.sparse.external_data
                )
            elif page > 0 and page - 1 < len(self.pages):
                var p = page - 1
                use_sparse = (
                    len(self.pages[p].data) == 0
                    and not self.pages[p].sparse.external_data
                )
        if page < 0 or page >= self.page_count():
            return
        if use_sparse:
            if page == 0:
                self.sparse.push(
                    Int(x), Int(y), Int(w), Int(h), False, mask.copy()
                )
                self.dirty = _union_optional_rows(
                    self.dirty,
                    Optional[Tuple[UInt32, UInt32]]((y - 1, y + h + 1)),
                )
            else:
                var p = page - 1
                self.pages[p].sparse.push(
                    Int(x), Int(y), Int(w), Int(h), False, mask.copy()
                )
                self.pages[p].dirty = _union_optional_rows(
                    self.pages[p].dirty,
                    Optional[Tuple[UInt32, UInt32]]((y - 1, y + h + 1)),
                )
            self.bump_page_rev(page)
            return
        self.ensure_page_rows(page, y + h + 1)
        var stride = Int(ATLAS_SIZE)
        var x0 = Int(x) - 1
        var x1 = Int(x + w) + 1
        var y0 = Int(y) - 1
        var y1 = Int(y + h) + 1
        for col in range(x0, x1 + 1):
            if page == 0:
                self.data[y0 * stride + col] = 0
                self.data[y1 * stride + col] = 0
            else:
                self.pages[page - 1].data[y0 * stride + col] = 0
                self.pages[page - 1].data[y1 * stride + col] = 0
        for row in range(Int(h)):
            var line = (Int(y) + row) * stride
            if page == 0:
                self.data[line + x0] = 0
                self.data[line + x1] = 0
                for col in range(Int(w)):
                    self.data[line + Int(x) + col] = mask[row * Int(w) + col]
            else:
                self.pages[page - 1].data[line + x0] = 0
                self.pages[page - 1].data[line + x1] = 0
                for col in range(Int(w)):
                    self.pages[page - 1].data[line + Int(x) + col] = mask[
                        row * Int(w) + col
                    ]
        self.bump_page_rev(page)
        self.mark_dirty_rect(page, x - 1, y - 1, x + w + 1, y + h + 1)
        if page == 0:
            self.sparse.record_cpu_slot(Int(x), Int(y), Int(w), Int(h), False)
        else:
            self.pages[page - 1].sparse.record_cpu_slot(
                Int(x), Int(y), Int(w), Int(h), False
            )

    def mark_dirty_rect(
        mut self,
        page: Int,
        x0: UInt32,
        y0: UInt32,
        x1: UInt32,
        y1: UInt32,
    ):
        if page < 0 or page >= self.page_count():
            return
        if page == 0:
            var previous = self.dirty
            if previous:
                var old = previous.value()
                self.dirty = Optional[Tuple[UInt32, UInt32]](
                    (min(old[0], y0), max(old[1], y1))
                )
            else:
                self.dirty = Optional[Tuple[UInt32, UInt32]]((y0, y1))
            if not previous:
                self.dirty_rect = Optional[
                    Tuple[UInt32, UInt32, UInt32, UInt32]
                ]((x0, y0, x1, y1))
            elif (
                self.dirty_rect
                and self.dirty_rect.value()[1] == previous.value()[0]
                and self.dirty_rect.value()[3] == previous.value()[1]
            ):
                var old_rect = self.dirty_rect.value()
                self.dirty_rect = Optional[
                    Tuple[UInt32, UInt32, UInt32, UInt32]
                ](
                    (
                        min(old_rect[0], x0),
                        min(old_rect[1], y0),
                        max(old_rect[2], x1),
                        max(old_rect[3], y1),
                    )
                )
            else:
                self.dirty_rect = None
        else:
            var p = page - 1
            var previous = self.pages[p].dirty
            if previous:
                var old = previous.value()
                self.pages[p].dirty = Optional[Tuple[UInt32, UInt32]](
                    (min(old[0], y0), max(old[1], y1))
                )
            else:
                self.pages[p].dirty = Optional[Tuple[UInt32, UInt32]]((y0, y1))
            if not previous:
                self.pages[p].dirty_rect = Optional[
                    Tuple[UInt32, UInt32, UInt32, UInt32]
                ]((x0, y0, x1, y1))
            elif (
                self.pages[p].dirty_rect
                and self.pages[p].dirty_rect.value()[1] == previous.value()[0]
                and self.pages[p].dirty_rect.value()[3] == previous.value()[1]
            ):
                var old_rect = self.pages[p].dirty_rect.value()
                self.pages[p].dirty_rect = Optional[
                    Tuple[UInt32, UInt32, UInt32, UInt32]
                ](
                    (
                        min(old_rect[0], x0),
                        min(old_rect[1], y0),
                        max(old_rect[2], x1),
                        max(old_rect[3], y1),
                    )
                )
            else:
                self.pages[p].dirty_rect = None

    def merge_sparse_into_cpu_page(mut self, page: Int):
        if page < 0 or page >= self.page_count():
            return
        if page == 0:
            if (
                not self.sparse.has_masks()
                and not self.sparse.has_pending_work()
            ):
                return
            var skip = _row_band(self.dirty) if len(self.data) > 0 else RowBand(
                False, 0, 0
            )
            var pending = self.sparse.merge_into_cpu_data(self.data, skip)
            if pending.present:
                self.dirty = _union_optional_rows(
                    self.dirty,
                    Optional[Tuple[UInt32, UInt32]](
                        (UInt32(pending.y0), UInt32(pending.y1))
                    ),
                )
                self.dirty_rect = None
        else:
            var p = page - 1
            if (
                not self.pages[p].sparse.has_masks()
                and not self.pages[p].sparse.has_pending_work()
            ):
                return
            var skip = _row_band(self.pages[p].dirty) if len(
                self.pages[p].data
            ) > 0 else RowBand(False, 0, 0)
            var pending = self.pages[p].sparse.merge_into_cpu_data(
                self.pages[p].data, skip
            )
            if pending.present:
                self.pages[p].dirty = _union_optional_rows(
                    self.pages[p].dirty,
                    Optional[Tuple[UInt32, UInt32]](
                        (UInt32(pending.y0), UInt32(pending.y1))
                    ),
                )
                self.pages[p].dirty_rect = None

    def release_cpu_page(mut self, page: Int):
        if page < 0 or page >= self.page_count():
            return
        if page == 0:
            if self.sparse.external_data or len(self.data) == 0:
                return
            self.sparse.migrate_from_cpu(self.data.copy())
            self.data = List[UInt8]()
        else:
            var p = page - 1
            if (
                self.pages[p].sparse.external_data
                or len(self.pages[p].data) == 0
            ):
                return
            self.pages[p].sparse.migrate_from_cpu(self.pages[p].data.copy())
            self.pages[p].data = List[UInt8]()

    def release_cpu_pages(mut self):
        self.backing_value = AtlasBacking.Gpu
        for page in range(self.page_count()):
            self.release_cpu_page(page)

    def drain_sparse_uploads(
        mut self, page: Int, force_full: Bool
    ) raises -> DrainResult:
        if page < 0 or page >= self.page_count():
            return DrainResult(False, False, List[UploadRect]())
        var dirty: Optional[Tuple[UInt32, UInt32]]
        var shelf_used = (
            self.shelf.used_rows() if page
            == 0 else self.pages[page - 1].shelf.used_rows()
        )
        var sparse_full: Bool
        var has_sparse_pending: Bool
        if page == 0:
            dirty = self.dirty
            self.dirty = None
            self.dirty_rect = None
            self.sparse.resent_by_atlas = False
            sparse_full = self.sparse.full_resend
            has_sparse_pending = self.sparse.has_pending_work()
        else:
            var p = page - 1
            dirty = self.pages[p].dirty
            self.pages[p].dirty = None
            self.pages[p].dirty_rect = None
            self.pages[p].sparse.resent_by_atlas = False
            sparse_full = self.pages[p].sparse.full_resend
            has_sparse_pending = self.pages[p].sparse.has_pending_work()
        var clipped = _optional_rows(clamp_rows(_row_band(dirty)))
        var external_dirty = (
            Bool(clipped) and not has_sparse_pending and not force_full
        )
        if not force_full and not has_sparse_pending and not clipped:
            return DrainResult(False, False, List[UploadRect]())
        var resend = force_full or sparse_full or external_dirty
        var full_rows = _union_optional_rows(clipped, shelf_used)
        var result: DrainResult
        if page == 0:
            result = self.sparse.drain_uploads(resend)
        else:
            result = self.pages[page - 1].sparse.drain_uploads(resend)
        if result.did_full:
            if full_rows:
                self.rows_uploaded(
                    page, full_rows.value()[0], full_rows.value()[1]
                )
            else:
                self.bump_upload_gen()
        else:
            self.bump_upload_gen()
        self.maybe_mark_page_drained(page)
        result.non_append = (
            result.did_full or result.non_append or external_dirty
        )
        return result^

    def copy_mask_bytes(
        self, page: Int, x: UInt32, y: UInt32, w: UInt32, h: UInt32
    ) -> Optional[List[UInt8]]:
        if page < 0 or page >= self.page_count():
            return None
        if w == 0 or h == 0:
            return Optional[List[UInt8]](List[UInt8]())
        var data_len = len(self.data) if page == 0 else len(
            self.pages[page - 1].data
        )
        if data_len > 0:
            if x + w > ATLAS_SIZE or UInt64(y + h) * UInt64(
                ATLAS_SIZE
            ) > UInt64(data_len):
                return None
            var out = List[UInt8](length=Int(w * h), fill=0)
            for row in range(Int(h)):
                var src = Int((y + UInt32(row)) * ATLAS_SIZE + x)
                for col in range(Int(w)):
                    if page == 0:
                        out[row * Int(w) + col] = self.data[src + col]
                    else:
                        out[row * Int(w) + col] = self.pages[page - 1].data[
                            src + col
                        ]
            return Optional[List[UInt8]](out^)
        if page == 0:
            return self.sparse.find_mask(Int(x), Int(y), Int(w), Int(h))
        return self.pages[page - 1].sparse.find_mask(
            Int(x), Int(y), Int(w), Int(h)
        )

    def read_page_alpha(self, page: Int) -> List[UInt8]:
        if page < 0 or page >= self.page_count():
            return List[UInt8]()
        if page == 0:
            if len(self.data) > 0:
                return self.data.copy()
        elif len(self.pages[page - 1].data) > 0:
            return self.pages[page - 1].data.copy()
        var used = (
            self.shelf.used_rows() if page
            == 0 else self.pages[page - 1].shelf.used_rows()
        )
        if not used:
            return List[UInt8]()
        var out = List[UInt8](length=Int(used.value()[1] * ATLAS_SIZE), fill=0)
        if page == 0:
            self.sparse.blit_into(out)
        else:
            self.pages[page - 1].sparse.blit_into(out)
        return out^

    def page_count(self) -> Int:
        return len(self.pages) + 1

    def page_used_rows(self, page: Int) -> UInt32:
        if page == 0:
            var rows = union_rows(_row_band(self.dirty), _row_band(self.shelf.used_rows()))
            return UInt32(rows.y1 if rows.present else 0)
        if page > 0 and page - 1 < len(self.pages):
            var rows = union_rows(
                _row_band(self.pages[page - 1].dirty),
                _row_band(self.pages[page - 1].shelf.used_rows()),
            )
            return UInt32(rows.y1 if rows.present else 0)
        return UInt32(0)

    def cpu_residency(self) -> AtlasCpuResidency:
        var out = AtlasCpuResidency.empty()
        var page = logical_page_residency(self.data, self.shelf.used_rows(), self.dirty)
        out.allocated_bytes += page.allocated_bytes
        out.used_bytes += page.used_bytes
        out.pinned_bytes += page.pinned_bytes
        out.evictable_bytes += page.evictable_bytes
        out.allocations += page.allocations
        for i in range(len(self.pages)):
            page = logical_page_residency(
                self.pages[i].data,
                self.pages[i].shelf.used_rows(),
                self.pages[i].dirty,
            )
            out.allocated_bytes += page.allocated_bytes
            out.used_bytes += page.used_bytes
            out.pinned_bytes += page.pinned_bytes
            out.evictable_bytes += page.evictable_bytes
            out.allocations += page.allocations
        var sparse_bytes = _sparse_bytes(self.sparse)
        for i in range(len(self.pages)):
            sparse_bytes += _sparse_bytes(self.pages[i].sparse)
        if sparse_bytes > 0:
            out.allocated_bytes += UInt64(sparse_bytes)
            out.used_bytes += UInt64(sparse_bytes)
            out.pinned_bytes += UInt64(sparse_bytes)
            out.allocations += 1
        var outline_bytes = len(self.outlines.texels) * 16
        if outline_bytes > 0:
            out.allocated_bytes += UInt64(outline_bytes)
            out.used_bytes += UInt64(outline_bytes)
            out.pinned_bytes += UInt64(outline_bytes)
            out.allocations += 1
        return out

    def has_masks(self) -> Bool:
        return (
            self.shelf.non_empty()
            or len(self.pages) > 0
            or len(self.map) > 0
            or len(self.icons) > 0
            or len(self.data) > 0
            or Bool(self.dirty)
            or self.sparse.has_masks()
            or self.sparse.has_pending_work()
            or self.has_pending_fills()
            or self.outlines.has_records()
        )

    def resets(self) -> UInt64:
        return self.resets_count

    def clock(self) -> UInt64:
        return self.clock_value

    def global_clock(self) -> UInt64:
        return self.clock_value - self.page_clock_value

    def rasterized(self) -> UInt64:
        return self.rasterized_count

    def missed(self) -> UInt64:
        return self.missed_count

    def missed_this_frame(self) -> Bool:
        return self.missed_this_frame_value

    def glyph_entries(self) -> Int:
        return len(self.map)

    def page_gen(self, page: Int) -> UInt64:
        if page == 0:
            return self.page0_gen
        if page < 0 or page - 1 >= len(self.pages):
            return 0
        return self.pages[page - 1].epoch

    def page_gens(self) -> List[UInt64]:
        var out = List[UInt64]()
        for page in range(MAX_OVERFLOW_PAGES):
            out.append(self.page_gen(page))
        return out^

    def steady_pages(self) -> Int:
        return MAX_STEADY_PAGES_LCD if self.lcd else MAX_STEADY_PAGES

    def gpu_only_count(self, page: Int) -> UInt32:
        if page < 0 or page >= len(self.gpu_only_counts):
            return 0
        return self.gpu_only_counts[page]

    def has_gpu_masks(self) -> Bool:
        for count in self.gpu_mask_counts:
            if count > 0:
                return True
        return False

    def has_gpu_masks_on_page(self, page: Int) -> Bool:
        return (
            page >= 0
            and page < len(self.gpu_mask_counts)
            and self.gpu_mask_counts[page] > 0
        )

    def _shelf_alloc(
        mut self, page: Int, w: UInt32, h: UInt32
    ) -> Optional[Tuple[UInt32, UInt32]]:
        if page == 0:
            return self.shelf.alloc(w, h)
        if page - 1 >= len(self.pages):
            return None
        return self.pages[page - 1].shelf.alloc(w, h)

    def _shelf_full(self, page: Int) -> Bool:
        if page == 0:
            return self.shelf.full
        if page - 1 >= len(self.pages):
            return True
        return self.pages[page - 1].shelf.full

    def _shelf_non_empty(self, page: Int) -> Bool:
        if page == 0:
            return self.shelf.non_empty()
        if page - 1 >= len(self.pages):
            return False
        return self.pages[page - 1].shelf.non_empty()

    def _shelf_used(self, page: Int) -> Use:
        if page == 0:
            return self.shelf.used
        return self.pages[page - 1].shelf.used

    def _shelf_age(self, page: Int) -> UInt64:
        if page == 0:
            return self.shelf.age
        return self.pages[page - 1].shelf.age

    def _shelf_live(self, page: Int) -> UInt32:
        if page == 0:
            return self.shelf.live_texels
        return self.pages[page - 1].shelf.live_texels

    def _shelf_packed(self, page: Int) -> UInt32:
        if page == 0:
            return self.shelf.packed_texels
        return self.pages[page - 1].shelf.packed_texels

    def _shelf_set_full(mut self, page: Int, full: Bool):
        if page == 0:
            self.shelf.full = full
        elif page - 1 < len(self.pages):
            self.pages[page - 1].shelf.full = full

    def _try_alloc(
        mut self, page: Int, w: UInt32, h: UInt32
    ) -> Optional[Tuple[Int, UInt32, UInt32]]:
        var got = self._shelf_alloc(page, w, h)
        if not got:
            return None
        var point = got.value()
        return Optional[Tuple[Int, UInt32, UInt32]]((page, point[0], point[1]))

    def place(
        mut self, w: UInt32, h: UInt32
    ) -> Optional[Tuple[Int, UInt32, UInt32]]:
        if w == 0 or h == 0 or w + 2 > ATLAS_SIZE or h + 2 > ATLAS_SIZE:
            return None
        var total = self.page_count()
        for page in range(total):
            if not self._shelf_full(page):
                var got = self._try_alloc(page, w, h)
                if got:
                    return got
        for page in range(total):
            var got = self._try_alloc(page, w, h)
            if got:
                return got
        var victim = -1
        var best_age: UInt64 = UInt64.max
        for page in range(total):
            if self._shelf_used(page) == Use.Idle and self._shelf_non_empty(
                page
            ):
                if self._shelf_age(page) < best_age:
                    victim = page
                    best_age = self._shelf_age(page)
        if victim < 0 and total >= self.steady_pages():
            var best_live = UInt32.max
            best_age = UInt64.max
            for page in range(total):
                if self._shelf_used(
                    page
                ) != Use.ThisFrame and self._shelf_non_empty(page):
                    var live = self._shelf_live(page)
                    var age = self._shelf_age(page)
                    if live < best_live or (
                        live == best_live and age < best_age
                    ):
                        victim = page
                        best_live = live
                        best_age = age
        if victim >= 0:
            self.evict_page(victim)
            return self._try_alloc(victim, w, h)
        if total < MAX_OVERFLOW_PAGES:
            self.clock_value += 1
            self.page_clock_value += 1
            var page = AtlasPage(
                self.clock_value, self.page_gen_counter.alloc()
            )
            var got = page.shelf.alloc(w, h)
            if not got:
                return None
            var point = got.value()
            self.pages.append(page^)
            return Optional[Tuple[Int, UInt32, UInt32]](
                (len(self.pages), point[0], point[1])
            )
        self.missed_count += 1
        self.missed_this_frame_value = True
        return None

    def _ensure_page_data(mut self, page: Int, need_rows: Int):
        if page == 0:
            ensure_rows(self.data, need_rows)
        elif page - 1 < len(self.pages):
            ensure_rows(self.pages[page - 1].data, need_rows)

    def _write_mask(
        mut self,
        page: Int,
        x: UInt32,
        y: UInt32,
        w: UInt32,
        h: UInt32,
        src: List[UInt8],
    ):
        if self.backing_value == AtlasBacking.Gpu:
            if (
                page == 0
                and len(self.data) == 0
                and not self.sparse.external_data
            ):
                self.sparse.push(
                    Int(x), Int(y), Int(w), Int(h), False, src.copy()
                )
                self.dirty = _union_optional_rows(
                    self.dirty,
                    Optional[Tuple[UInt32, UInt32]]((y - 1, y + h + 1)),
                )
                self.dirty_rect = None
                self.bump_page_rev(page)
                return
            if (
                page > 0
                and page - 1 < len(self.pages)
                and len(self.pages[page - 1].data) == 0
                and not self.pages[page - 1].sparse.external_data
            ):
                var p = page - 1
                self.pages[p].sparse.push(
                    Int(x), Int(y), Int(w), Int(h), False, src.copy()
                )
                self.pages[p].dirty = _union_optional_rows(
                    self.pages[p].dirty,
                    Optional[Tuple[UInt32, UInt32]]((y - 1, y + h + 1)),
                )
                self.pages[p].dirty_rect = None
                self.bump_page_rev(page)
                return
        self._ensure_page_data(page, Int(min(y + h + 1, ATLAS_SIZE)))
        var row_width = Int(ATLAS_SIZE)
        var ax = Int(x)
        var ay = Int(y)
        var iw = Int(w)
        var ih = Int(h)
        for row in range(ih + 2):
            var py = ay + row - 1
            var base = py * row_width + ax - 1
            for col in range(iw + 2):
                var value: UInt8 = 0
                if row > 0 and row <= ih and col > 0 and col <= iw:
                    value = src[(row - 1) * iw + col - 1]
                if page == 0:
                    self.data[base + col] = value
                else:
                    self.pages[page - 1].data[base + col] = value
        var y0 = UInt32(ay - 1)
        var y1 = UInt32(min(ay + ih + 1, Int(ATLAS_SIZE)))
        if page == 0:
            if self.dirty:
                var old = self.dirty.value()
                self.dirty = Optional[Tuple[UInt32, UInt32]](
                    (min(old[0], y0), max(old[1], y1))
                )
            else:
                self.dirty = Optional[Tuple[UInt32, UInt32]]((y0, y1))
        else:
            var p = page - 1
            if self.pages[p].dirty:
                var old = self.pages[p].dirty.value()
                self.pages[p].dirty = Optional[Tuple[UInt32, UInt32]](
                    (min(old[0], y0), max(old[1], y1))
                )
            else:
                self.pages[p].dirty = Optional[Tuple[UInt32, UInt32]]((y0, y1))
        if page == 0:
            self.sparse.record_cpu_slot(Int(x), Int(y), Int(w), Int(h), False)
        else:
            self.pages[page - 1].sparse.record_cpu_slot(
                Int(x), Int(y), Int(w), Int(h), False
            )
        self.bump_page_rev(page)

    def put(
        mut self, w: UInt32, h: UInt32, src: List[UInt8], left: Int, top: Int
    ) -> Optional[AtlasGlyph]:
        if UInt64(w) * UInt64(h) > UInt64(len(src)):
            return None
        var placed = self.place(w, h)
        if not placed:
            return None
        var slot = placed.value()
        self._write_mask(slot[0], slot[1], slot[2], w, h, src)
        self.rasterized_count += 1
        return Optional[AtlasGlyph](
            AtlasGlyph.new(slot[0], slot[1], slot[2], w, h, left, top, False)
        )

    def _is_pending(self, state: Residency) -> Bool:
        match state:
            case Residency.Pending(_, _):
                return True
            case _:
                return False

    def _is_gpu_mask(self, state: Residency) -> Bool:
        match state:
            case Residency.GpuMask(_):
                return True
            case _:
                return False

    def _gpu_page(self, state: Residency) -> Int:
        var mask = state.mask()
        if not mask or not state.outline_filled():
            return -1
        return Int(mask.value().page)

    def _track_gpu(mut self, key: GlyphKey, state: Residency):
        var page = self._gpu_page(state)
        if page < 0:
            return
        while len(self.gpu_keys) <= page:
            self.gpu_keys.append(List[GlyphKey]())
        var at = len(self.gpu_keys[page])
        self.gpu_keys[page].append(key)
        self.gpu_key_index[key] = UInt32(at)
        if page < len(self.gpu_only_counts):
            self.gpu_only_counts[page] += 1
            if self._is_gpu_mask(state):
                self.gpu_mask_counts[page] += 1
        if self._is_pending(state):
            self.pending_fill_total += 1
        self.outline_fills = True

    def _untrack_gpu(mut self, key: GlyphKey, state: Residency):
        var page = self._gpu_page(state)
        if page < 0:
            return
        var found = self.gpu_key_index.get(key)
        if found and page < len(self.gpu_keys):
            var index = Int(found.value())
            if (
                index < len(self.gpu_keys[page])
                and self.gpu_keys[page][index] == key
            ):
                var last = len(self.gpu_keys[page]) - 1
                if index != last:
                    var moved = self.gpu_keys[page][last]
                    self.gpu_keys[page][index] = moved
                    self.gpu_key_index[moved] = UInt32(index)
                _ = self.gpu_keys[page].pop()
        _ = self.gpu_key_index.pop(key, UInt32(0))
        if page < len(self.gpu_only_counts):
            self.gpu_only_counts[page] = self.gpu_only_counts[page] - UInt32(
                self.gpu_only_counts[page] > 0
            )
            if self._is_gpu_mask(state):
                self.gpu_mask_counts[page] = self.gpu_mask_counts[
                    page
                ] - UInt32(self.gpu_mask_counts[page] > 0)
        if self._is_pending(state):
            self.pending_fill_total = self.pending_fill_total - UInt32(
                self.pending_fill_total > 0
            )
        var any_live = False
        for count in self.gpu_only_counts:
            any_live = any_live or count > 0
        self.outline_fills = any_live
        if not any_live:
            self.cg_hint_pipeline = CgHintPipeline.None_()

    def set_residency(mut self, key: GlyphKey, state: Residency):
        var old = self.map.get(key)
        if old:
            var previous = old.value()
            var old_page = self._gpu_page(previous)
            var new_page = self._gpu_page(state)
            if old_page >= 0 and old_page == new_page:
                if self._is_pending(previous) and not self._is_pending(state):
                    self.pending_fill_total -= UInt32(
                        self.pending_fill_total > 0
                    )
                elif not self._is_pending(previous) and self._is_pending(state):
                    self.pending_fill_total += 1
                if self._is_gpu_mask(previous) and not self._is_gpu_mask(state):
                    self.gpu_mask_counts[old_page] -= UInt32(
                        self.gpu_mask_counts[old_page] > 0
                    )
                elif not self._is_gpu_mask(previous) and self._is_gpu_mask(
                    state
                ):
                    self.gpu_mask_counts[old_page] += 1
                self.map[key] = state
                return
            self._untrack_gpu(key, previous)
        self.map[key] = state
        self._track_gpu(key, state)

    def _remove_residency(mut self, key: GlyphKey) -> Optional[Residency]:
        var got = self.map.get(key)
        if not got:
            return None
        var old = got.value()
        _ = self.map.pop(key, Residency.Blank())
        if old.outline_filled():
            self._untrack_gpu(key, old)
        return Optional[Residency](old)

    def reserve(
        mut self,
        key: GlyphKey,
        w: UInt32,
        h: UInt32,
        left: Int,
        top: Int,
        fill: Fill,
    ) -> Optional[AtlasGlyph]:
        var placed = self.place(w, h)
        if not placed:
            return None
        var slot = placed.value()
        self._ensure_page_data(slot[0], Int(min(slot[2] + h + 1, ATLAS_SIZE)))
        var zeros = List[UInt8](length=Int(w * h), fill=0)
        self._write_mask(slot[0], slot[1], slot[2], w, h, zeros)
        var glyph = AtlasGlyph.new(
            slot[0], slot[1], slot[2], w, h, left, top, fill.is_lcd()
        )
        self.set_residency(key, Residency.Pending(glyph, fill))
        push_fill(self.fills, slot[0], key)
        self.rasterized_count += 1
        self.outline_epoch = OutlineEpochState.Filling()
        return Optional[AtlasGlyph](glyph)

    def _sync_gpu_bookkeeping(mut self):
        self.gpu_only_counts.clear()
        self.gpu_mask_counts.clear()
        for _ in range(MAX_OVERFLOW_PAGES):
            self.gpu_only_counts.append(0)
            self.gpu_mask_counts.append(0)
        self.pending_fill_total = 0
        self.gpu_keys = List[List[GlyphKey]]()
        self.gpu_key_index = GlyphMap[UInt32]()
        self.outline_fills = False
        var entries = List[Tuple[GlyphKey, Residency]]()
        for item in self.map.items():
            entries.append((item.key, item.value))
        for entry in entries:
            var page = self._gpu_page(entry[1])
            if page >= 0:
                self._track_gpu(entry[0], entry[1])

    def _bump_slot_eviction(mut self, affected_pages: List[Int]):
        if len(affected_pages) == 0:
            return
        self.resets_count += 1
        self.clock_value += 1
        for page in affected_pages:
            var next_gen = self.page_gen_counter.alloc()
            if page == 0:
                self.page0_gen = next_gen
            elif page > 0 and page - 1 < len(self.pages):
                self.pages[page - 1].epoch = next_gen
        self.outlines.release_keeping_backing()

    def rows_uploaded(mut self, page: Int, y0: UInt32, y1: UInt32):
        var keys = List[GlyphKey]()
        for item in self.map.items():
            keys.append(item.key)
        var evicted = False
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            var state = got.value()
            var effects = state.step(
                ResidencyEvent.RowsUploaded(UInt16(page), y0, y1)
            )
            if len(effects) == 0:
                continue
            match effects.items[0]:
                case ResidencyEffect.Queue():
                    self.set_residency(key, state)
                    push_fill(self.fills, page, key)
                case ResidencyEffect.Evict():
                    var mask = state.mask()
                    if mask:
                        self._forget_slot(mask.value())
                    _ = self._remove_residency(key)
                    evicted = True
        if evicted:
            var affected = List[Int]()
            affected.append(page)
            self._bump_slot_eviction(affected)
        self._sync_gpu_bookkeeping()

    def _forget_slot(mut self, glyph: AtlasGlyph):
        if glyph.page == 0:
            self.shelf.forget(glyph.x, glyph.y, glyph.texels())
        elif Int(glyph.page) - 1 < len(self.pages):
            self.pages[Int(glyph.page) - 1].shelf.forget(
                glyph.x, glyph.y, glyph.texels()
            )

    def _rebuild_fill_queue(mut self):
        self.fills = List[List[GlyphKey]]()
        for item in self.map.items():
            match item.value:
                case Residency.Pending(g, _):
                    push_fill(self.fills, Int(g.page), item.key)
                case _:
                    pass

    def take_fills(mut self) -> List[Tuple[Int, List[QueuedFill]]]:
        var out = List[Tuple[Int, List[QueuedFill]]]()
        var evicted_pages = List[Int]()
        for page in range(len(self.fills)):
            var batch = List[QueuedFill]()
            var queued_keys = List[GlyphKey]()
            for key in self.fills[page]:
                queued_keys.append(key)
            for key in queued_keys:
                var got = self.map.get(key)
                if not got:
                    continue
                match got.value():
                    case Residency.Pending(g, fill):
                        if Int(g.page) == page:
                            if fill.is_lcd_bgr():
                                self._forget_slot(g)
                                _ = self._remove_residency(key)
                                var seen = False
                                for prior in evicted_pages:
                                    seen = seen or prior == page
                                if not seen:
                                    evicted_pages.append(page)
                            else:
                                self.set_residency(
                                    key, Residency.Filled(g, fill)
                                )
                                batch.append(queued_fill(g, fill))
                    case _:
                        pass
            self.fills[page].clear()
            if len(batch) > 0:
                out.append((page, batch^))
        self._sync_gpu_bookkeeping()
        self._bump_slot_eviction(evicted_pages)
        self.step_outline_epoch(
            OutlineEpochEvent.FillsDrained(self.outlines.has_records())
        )
        return out^

    def take_cpu_fills(mut self) -> List[Tuple[Int, List[QueuedFill]]]:
        var out = List[Tuple[Int, List[QueuedFill]]]()
        var evicted_pages = List[Int]()
        for page in range(len(self.fills)):
            var batch = List[QueuedFill]()
            var queued_keys = List[GlyphKey]()
            for key in self.fills[page]:
                queued_keys.append(key)
            for key in queued_keys:
                var got = self.map.get(key)
                if not got:
                    continue
                match got.value():
                    case Residency.Pending(g, fill):
                        if Int(g.page) == page and self.outlines.has_cpu_record(
                            fill.record, fill.hint
                        ):
                            self.set_residency(key, Residency.Uploaded(g))
                            batch.append(queued_fill(g, fill))
                        elif Int(g.page) == page and fill.is_lcd_bgr():
                            self._forget_slot(g)
                            _ = self._remove_residency(key)
                            var seen = False
                            for prior in evicted_pages:
                                seen = seen or prior == page
                            if not seen:
                                evicted_pages.append(page)
                    case _:
                        pass
            self.fills[page].clear()
            if len(batch) > 0:
                out.append((page, batch^))
        self._sync_gpu_bookkeeping()
        self._bump_slot_eviction(evicted_pages)
        return out^

    def flush_cpu_only_fills(mut self) -> Bool:
        var changed = False
        var keys = List[GlyphKey]()
        for item in self.map.items():
            keys.append(item.key)
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            match got.value():
                case Residency.Pending(g, fill):
                    if fill.is_lcd_bgr() and not self.outlines.has_cpu_record(
                        fill.record, fill.hint
                    ):
                        self._forget_slot(g)
                        _ = self._remove_residency(key)
                        changed = True
                case _:
                    pass
        if changed:
            self._rebuild_fill_queue()
            self._sync_gpu_bookkeeping()
        return changed

    def flush_all_fills_on_cpu(mut self) -> Bool:
        var changed = False
        var keys = List[GlyphKey]()
        for item in self.map.items():
            keys.append(item.key)
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            match got.value():
                case Residency.Pending(g, fill):
                    if self.outlines.has_cpu_record(fill.record, fill.hint):
                        self.set_residency(key, Residency.Uploaded(g))
                        changed = True
                    elif fill.is_lcd_bgr():
                        self._forget_slot(g)
                        _ = self._remove_residency(key)
                        changed = True
                case _:
                    pass
        if changed:
            self._rebuild_fill_queue()
            self._sync_gpu_bookkeeping()
        return changed

    def promote_settled_outlines(mut self) -> Bool:
        if self.pending_fill_total > 0:
            return False
        for queue in self.fills:
            if len(queue) > 0:
                return False
        var keys = List[GlyphKey]()
        for item in self.map.items():
            keys.append(item.key)
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            match got.value():
                case Residency.Filled(g, _):
                    self.set_residency(key, Residency.GpuMask(g))
                case _:
                    pass
        self._sync_gpu_bookkeeping()
        self.outlines.release_keeping_backing()
        return True

    def _can_promote_gpu_outlines(self) -> Bool:
        return (
            self.backing_value == AtlasBacking.Gpu
            and self.outlines.backing == OutlineBacking.Gpu
            and not self.has_pending_fills()
            and not self.outlines.has_dirty_texels()
        )

    def step_outline_epoch(mut self, event: OutlineEpochEvent):
        var effects = step_outline_epoch(self.outline_epoch, event)
        for effect in effects.items:
            match effect:
                case OutlineEpochEffect.PromoteAndRelease:
                    if not self.promote_settled_outlines():
                        self.outline_epoch = OutlineEpochState.Filling()

    def begin_outline_frame(mut self, pin_outlines: Bool):
        if self.outlines.begin_frame(pin_outlines):
            self.forget_outline_records()
        elif (
            not pin_outlines
            and self.outlines.exceeds_active_soft_rows()
            and self._can_promote_gpu_outlines()
            and self.promote_settled_outlines()
        ):
            self.step_outline_epoch(OutlineEpochEvent.Cleared())
        self.step_outline_epoch(
            OutlineEpochEvent.BeginFrame(
                pin_outlines,
                self.has_pending_fills(),
                self.outlines.has_records(),
            )
        )

    def trim_settled_outlines(mut self):
        var can_release = (
            self._can_promote_gpu_outlines()
            and self.outlines.rows() > OUTLINE_MIN_ROWS
        )
        self.step_outline_epoch(OutlineEpochEvent.TrimUnused(can_release))

    def rest_outlines(mut self):
        var can_release = (
            self._can_promote_gpu_outlines()
            and self.outlines.rows() > OUTLINE_MIN_ROWS
        )
        self.step_outline_epoch(OutlineEpochEvent.Rest(can_release))

    def ensure_cpu_outlines(mut self) -> Bool:
        if self.outlines.backing == OutlineBacking.Cpu:
            return False
        if self.outlines.set_backing(OutlineBacking.Cpu):
            self.forget_outline_masks()
            return True
        return False

    def refill_gpu_masks(mut self):
        var keys = List[GlyphKey]()
        var affected = List[Int]()
        for item in self.map.items():
            keys.append(item.key)
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            match got.value():
                case Residency.GpuMask(g):
                    self._forget_slot(g)
                    _ = self._remove_residency(key)
                    var found = False
                    for p in affected:
                        found = found or p == Int(g.page)
                    if not found:
                        affected.append(Int(g.page))
                case Residency.Filled(g, fill):
                    self.set_residency(key, Residency.Pending(g, fill))
                    push_fill(self.fills, Int(g.page), key)
                case _:
                    pass
        self._sync_gpu_bookkeeping()
        self._bump_slot_eviction(affected)

    def forget_outline_records(mut self):
        var keys = List[GlyphKey]()
        var affected = List[Int]()
        for item in self.map.items():
            keys.append(item.key)
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            var drop = False
            match got.value():
                case Residency.Pending(g, _):
                    self._forget_slot(g)
                    drop = True
                    var found = False
                    for p in affected:
                        found = found or p == Int(g.page)
                    if not found:
                        affected.append(Int(g.page))
                case Residency.Filled(g, _):
                    self._forget_slot(g)
                    drop = True
                    var found = False
                    for p in affected:
                        found = found or p == Int(g.page)
                    if not found:
                        affected.append(Int(g.page))
                case _:
                    pass
            if drop:
                _ = self._remove_residency(key)
        self.fills.clear()
        self._sync_gpu_bookkeeping()
        self._bump_slot_eviction(affected)

    def forget_outline_masks(mut self):
        var keys = List[GlyphKey]()
        var affected = List[Int]()
        for item in self.map.items():
            keys.append(item.key)
        for key in keys:
            var got = self.map.get(key)
            if not got:
                continue
            var state = got.value()
            if state.outline_filled():
                var mask = state.mask()
                if mask:
                    self._forget_slot(mask.value())
                    var found = False
                    for p in affected:
                        found = found or p == Int(mask.value().page)
                    if not found:
                        affected.append(Int(mask.value().page))
                _ = self._remove_residency(key)
        self.fills.clear()
        self._sync_gpu_bookkeeping()
        self._bump_slot_eviction(affected)

    def evict_page(mut self, page: Int):
        if page < 0 or page >= self.page_count():
            return
        var keys = List[GlyphKey]()
        for item in self.map.items():
            var mask = item.value.mask()
            if mask and Int(mask.value().page) == page:
                keys.append(item.key)
        for key in keys:
            _ = self._remove_residency(key)
        if page < len(self.fills):
            self.fills[page].clear()
        self.clock_value += 1
        self.page_clock_value += 1
        self.resets_count += 1
        var age = self.clock_value
        var gen = self.page_gen_counter.alloc()
        if page == 0:
            self.dirty = None
            self.dirty_rect = None
            self.shelf.reset_keeping_capacity(age)
            self.shelf.evicted = True
            self.sparse.clear_keeping_capacity()
            self.page0_gen = gen
            self.page0_rev = 0
            self.page0_drained_rev = 0
        else:
            var i = page - 1
            self.pages[i].dirty = None
            self.pages[i].dirty_rect = None
            self.pages[i].shelf.reset_keeping_capacity(age)
            self.pages[i].shelf.evicted = True
            self.pages[i].sparse.clear_keeping_capacity()
            self.pages[i].epoch = gen
            self.pages[i].content_rev = 0
            self.pages[i].drained_rev = 0
        self._sync_gpu_bookkeeping()

    def touch(mut self, page: Int, texels: UInt32):
        if page < 0 or page >= self.page_count():
            return
        if page == 0:
            self.shelf.used = Use.ThisFrame
            self.shelf.count_texels(texels)
        else:
            self.pages[page - 1].shelf.used = Use.ThisFrame
            self.pages[page - 1].shelf.count_texels(texels)

    def begin_frame(mut self, pinned_mask: UInt32 = 0):
        self.missed_this_frame_value = False
        var total_live: UInt64 = 0
        var full_count = 0
        for page in range(self.page_count()):
            total_live += UInt64(self._shelf_live(page))
            full_count += Int(self._shelf_full(page))
        var steady = self.steady_pages()
        var half_page = UInt64(ATLAS_SIZE) * UInt64(ATLAS_SIZE) // 2
        var needed = Int(total_live // half_page) + steady
        needed = min(max(needed, steady), MAX_OVERFLOW_PAGES)
        if full_count >= needed or self.page_count() > needed:
            var victim = -1
            var best_live = UInt32.max
            var best_age = UInt64.max
            for page in range(min(needed, self.page_count())):
                if (
                    self._shelf_full(page)
                    and (pinned_mask & (UInt32(1) << UInt32(min(page, 31))))
                    == 0
                ):
                    var live = self._shelf_live(page)
                    var age = self._shelf_age(page)
                    if (
                        victim < 0
                        or live < best_live
                        or (live == best_live and age < best_age)
                    ):
                        victim = page
                        best_live = live
                        best_age = age
            if victim >= 0:
                self.evict_page(victim)
            for page in range(needed, self.page_count()):
                if (
                    pinned_mask & (UInt32(1) << UInt32(min(page, 31)))
                ) == 0 and self._shelf_non_empty(page):
                    self.evict_page(page)
        self.shelf.end_frame()
        for page in range(len(self.pages)):
            self.pages[page].shelf.end_frame()
        for page in range(self.page_count()):
            if (pinned_mask & (UInt32(1) << UInt32(min(page, 31)))) != 0:
                self.touch(page, 0)
        self.begin_outline_frame(pinned_mask != 0)

    def _page_busy_for_reclaim(self, page: Int) -> Bool:
        if page >= 0 and page < len(self.fills) and len(self.fills[page]) > 0:
            return True
        if page == 0:
            return Bool(self.dirty) or self.sparse.has_pending_work() or self.sparse.external_data
        if page > 0 and page - 1 < len(self.pages):
            return (
                Bool(self.pages[page - 1].dirty)
                or self.pages[page - 1].sparse.has_pending_work()
                or self.pages[page - 1].sparse.external_data
            )
        return False

    def reclaim_idle_pages(mut self) -> Bool:
        var reclaimed = False
        for page in range(1, self.page_count()):
            if (
                self.pages[page - 1].shelf.used == Use.Idle
                and self.pages[page - 1].shelf.non_empty()
                and not self._page_busy_for_reclaim(page)
            ):
                self.evict_page(page)
                reclaimed = True
        var popped = False
        while self.page_count() > 1:
            var last = self.page_count() - 1
            if (
                self.pages[last - 1].shelf.used != Use.Idle
                or self.pages[last - 1].shelf.non_empty()
                or self._page_busy_for_reclaim(last)
            ):
                break
            _ = self.pages.pop()
            var count = self.page_count()
            while len(self.fills) > count:
                _ = self.fills.pop()
            while len(self.gpu_keys) > count:
                _ = self.gpu_keys.pop()
            popped = True
            reclaimed = True
        var used_rows = self.page_used_rows(0)
        var live = max(self.shelf.live_texels, self.shelf.last_active_live_texels_value())
        var area = UInt64(used_rows) * UInt64(ATLAS_SIZE)
        if (
            self.shelf.used == Use.Idle
            and self.shelf.non_empty()
            and used_rows >= 512
            and UInt64(live) * UInt64(8) < area
            and not self._page_busy_for_reclaim(0)
        ):
            self.evict_page(0)
            reclaimed = True
        elif popped:
            self._sync_gpu_bookkeeping()
        return reclaimed

    def trim_unused(mut self):
        self.shelf.evicted = shrink_page_data(
            self.data, self.shelf.used_rows(), self.dirty, self.shelf.evicted
        )
        self.shelf.trim_unused()
        for page in range(len(self.pages)):
            self.pages[page].shelf.evicted = shrink_page_data(
                self.pages[page].data,
                self.pages[page].shelf.used_rows(),
                self.pages[page].dirty,
                self.pages[page].shelf.evicted,
            )
            self.pages[page].shelf.trim_unused()
            self.pages[page].sparse.trim_unused()
        self.sparse.trim_unused()
        self.trim_settled_outlines()
        self.gpu_keys = List[List[GlyphKey]]()
        self.gpu_key_index = GlyphMap[UInt32]()
        self._sync_gpu_bookkeeping()
        self.outlines.trim_unused()

    def shelf_packed_texels(self, page: Int) -> UInt32:
        return self._shelf_packed(page)

    def shelf_set_full(mut self, page: Int, full: Bool):
        self._shelf_set_full(page, full)

    def has_pending_fills(self) -> Bool:
        return self.pending_fill_total > 0

    def bump_upload_gen(mut self):
        self.upload_generation = (
            self.upload_generation + 1
        ) if self.upload_generation < UInt64.max else 1

    def upload_gen(self) -> UInt64:
        return self.upload_generation

    def release_masks_keeping_backing(mut self):
        self.map = GlyphMap[Residency]()
        self.fills = List[List[GlyphKey]]()
        self.gpu_keys = List[List[GlyphKey]]()
        self.gpu_key_index = GlyphMap[UInt32]()
        for page in range(MAX_OVERFLOW_PAGES):
            self.gpu_only_counts[page] = 0
            self.gpu_mask_counts[page] = 0
        self.pending_fill_total = 0
        self.outline_fills = False
