# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Paged glyph masks, atlas placement and GPU-fill residency bookkeeping."""

from std.collections import Dict, List, Optional
from rune_paint.atlas import ATLAS_SIZE, Fill, QueuedFill
from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_raster.atlas.fill.mod import (
    CgHintPipeline,
    OutlineEpochState,
    Residency,
    ResidencyEffect,
    ResidencyEvent,
    queued_fill,
)
from rune_text_raster.shared.atlas_glyph import AtlasGlyph
from rune_text_raster.shared.atlas_page import AtlasPage
from rune_text_raster.shared.glyph_key import GlyphKey, GlyphMap
from rune_text_raster.shared.outline_epoch import push_fill
from rune_text_raster.shared.shelf import PageGenCounter, Shelf, Use
from rune_text_raster.shared.sparse import SparsePage, ensure_rows
from rune_text_raster.outline.store.mod import OutlineStore
from rune_text_raster.shared.atlas_quad import IconKey


enum AtlasBacking(Copyable, ImplicitlyCopyable, Equatable):
    case Cpu
    case Gpu


comptime MAX_STEADY_PAGES: Int = 4
comptime MAX_STEADY_PAGES_LCD: Int = 5
comptime MAX_OVERFLOW_PAGES: Int = 8
comptime MAX_BLANKS: Int = 2048
comptime MAX_EMPTY_ICONS: Int = 1024
comptime ATLAS_CPU_START_ROWS: Int = 128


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
    var backing: AtlasBacking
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
        self.backing = AtlasBacking.Cpu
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

    def set_backing(mut self, backing: AtlasBacking):
        self.backing = backing

    def page_count(self) -> Int:
        return len(self.pages) + 1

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
        return page >= 0 and page < len(self.gpu_mask_counts) and self.gpu_mask_counts[page] > 0

    def _shelf_alloc(mut self, page: Int, w: UInt32, h: UInt32) -> Optional[Tuple[UInt32, UInt32]]:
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

    def _try_alloc(mut self, page: Int, w: UInt32, h: UInt32) -> Optional[Tuple[Int, UInt32, UInt32]]:
        var got = self._shelf_alloc(page, w, h)
        if not got:
            return None
        var point = got.value()
        return Optional[Tuple[Int, UInt32, UInt32]]((page, point[0], point[1]))

    def place(mut self, w: UInt32, h: UInt32) -> Optional[Tuple[Int, UInt32, UInt32]]:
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
            if self._shelf_used(page) == Use.Idle and self._shelf_non_empty(page):
                if self._shelf_age(page) < best_age:
                    victim = page
                    best_age = self._shelf_age(page)
        if victim < 0 and total >= self.steady_pages():
            var best_live = UInt32.max
            best_age = UInt64.max
            for page in range(total):
                if self._shelf_used(page) != Use.ThisFrame and self._shelf_non_empty(page):
                    var live = self._shelf_live(page)
                    var age = self._shelf_age(page)
                    if live < best_live or (live == best_live and age < best_age):
                        victim = page
                        best_live = live
                        best_age = age
        if victim >= 0:
            self.evict_page(victim)
            return self._try_alloc(victim, w, h)
        if total < MAX_OVERFLOW_PAGES:
            self.clock_value += 1
            self.page_clock_value += 1
            var page = AtlasPage(self.clock_value, self.page_gen_counter.alloc())
            var got = page.shelf.alloc(w, h)
            if not got:
                return None
            var point = got.value()
            self.pages.append(page^)
            return Optional[Tuple[Int, UInt32, UInt32]]((len(self.pages), point[0], point[1]))
        self.missed_count += 1
        self.missed_this_frame_value = True
        return None

    def _ensure_page_data(mut self, page: Int, need_rows: Int):
        if page == 0:
            ensure_rows(self.data, need_rows)
        elif page - 1 < len(self.pages):
            ensure_rows(self.pages[page - 1].data, need_rows)

    def _write_mask(mut self, page: Int, x: UInt32, y: UInt32, w: UInt32, h: UInt32, src: List[UInt8]):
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
                self.dirty = Optional[Tuple[UInt32, UInt32]]((min(old[0], y0), max(old[1], y1)))
            else:
                self.dirty = Optional[Tuple[UInt32, UInt32]]((y0, y1))
        else:
            var p = page - 1
            if self.pages[p].dirty:
                var old = self.pages[p].dirty.value()
                self.pages[p].dirty = Optional[Tuple[UInt32, UInt32]]((min(old[0], y0), max(old[1], y1)))
            else:
                self.pages[p].dirty = Optional[Tuple[UInt32, UInt32]]((y0, y1))

    def put(mut self, w: UInt32, h: UInt32, src: List[UInt8], left: Int, top: Int) -> Optional[AtlasGlyph]:
        var placed = self.place(w, h)
        if not placed:
            return None
        var slot = placed.value()
        self._write_mask(slot[0], slot[1], slot[2], w, h, src)
        self.rasterized_count += 1
        return Optional[AtlasGlyph](AtlasGlyph.new(slot[0], slot[1], slot[2], w, h, left, top, False))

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
            if index < len(self.gpu_keys[page]) and self.gpu_keys[page][index] == key:
                var last = len(self.gpu_keys[page]) - 1
                if index != last:
                    var moved = self.gpu_keys[page][last]
                    self.gpu_keys[page][index] = moved
                    self.gpu_key_index[moved] = UInt32(index)
                _ = self.gpu_keys[page].pop()
        _ = self.gpu_key_index.pop(key, UInt32(0))
        if page < len(self.gpu_only_counts):
            self.gpu_only_counts[page] = self.gpu_only_counts[page] - UInt32(self.gpu_only_counts[page] > 0)
            if self._is_gpu_mask(state):
                self.gpu_mask_counts[page] = self.gpu_mask_counts[page] - UInt32(self.gpu_mask_counts[page] > 0)
        if self._is_pending(state):
            self.pending_fill_total = self.pending_fill_total - UInt32(self.pending_fill_total > 0)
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
                    self.pending_fill_total -= UInt32(self.pending_fill_total > 0)
                elif not self._is_pending(previous) and self._is_pending(state):
                    self.pending_fill_total += 1
                if self._is_gpu_mask(previous) and not self._is_gpu_mask(state):
                    self.gpu_mask_counts[old_page] -= UInt32(self.gpu_mask_counts[old_page] > 0)
                elif not self._is_gpu_mask(previous) and self._is_gpu_mask(state):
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
        var glyph = AtlasGlyph.new(slot[0], slot[1], slot[2], w, h, left, top, fill.is_lcd())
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
            var effects = state.step(ResidencyEvent.RowsUploaded(UInt16(page), y0, y1))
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
            self.pages[Int(glyph.page) - 1].shelf.forget(glyph.x, glyph.y, glyph.texels())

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
                                self.set_residency(key, Residency.Filled(g, fill))
                                batch.append(queued_fill(g, fill))
                    case _:
                        pass
            self.fills[page].clear()
            if len(batch) > 0:
                out.append((page, batch^))
        self._sync_gpu_bookkeeping()
        self._bump_slot_eviction(evicted_pages)
        self.outline_epoch = OutlineEpochState.Settled(0)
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
                        if Int(g.page) == page and self.outlines.has_cpu_record(fill.record, fill.hint):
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
                    if fill.is_lcd_bgr() and not self.outlines.has_cpu_record(fill.record, fill.hint):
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
        return True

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
                if self._shelf_full(page) and (pinned_mask & (UInt32(1) << UInt32(min(page, 31)))) == 0:
                    var live = self._shelf_live(page)
                    var age = self._shelf_age(page)
                    if victim < 0 or live < best_live or (live == best_live and age < best_age):
                        victim = page
                        best_live = live
                        best_age = age
            if victim >= 0:
                self.evict_page(victim)
            for page in range(needed, self.page_count()):
                if (pinned_mask & (UInt32(1) << UInt32(min(page, 31)))) == 0 and self._shelf_non_empty(page):
                    self.evict_page(page)
        self.shelf.end_frame()
        for page in range(len(self.pages)):
            self.pages[page].shelf.end_frame()
        for page in range(self.page_count()):
            if (pinned_mask & (UInt32(1) << UInt32(min(page, 31)))) != 0:
                self.touch(page, 0)

    def reclaim_idle_pages(mut self) -> Bool:
        var changed = False
        var page = self.page_count() - 1
        while page > 0:
            if self.pages[page - 1].shelf.used == Use.Idle:
                if self.pages[page - 1].shelf.non_empty():
                    self.evict_page(page)
                _ = self.pages.pop()
                changed = True
                page = min(page, self.page_count() - 1)
            else:
                page -= 1
        return changed

    def trim_unused(mut self):
        self.shelf.trim_unused()
        for page in range(len(self.pages)):
            self.pages[page].shelf.trim_unused()
        self.gpu_keys = List[List[GlyphKey]]()
        self.gpu_key_index = GlyphMap[UInt32]()
        self._sync_gpu_bookkeeping()

    def shelf_packed_texels(self, page: Int) -> UInt32:
        return self._shelf_packed(page)

    def shelf_set_full(mut self, page: Int, full: Bool):
        self._shelf_set_full(page, full)

    def has_pending_fills(self) -> Bool:
        return self.pending_fill_total > 0

    def bump_upload_gen(mut self):
        self.upload_generation = (self.upload_generation + 1) if self.upload_generation < UInt64.max else 1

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
