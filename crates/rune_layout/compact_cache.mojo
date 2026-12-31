# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/cache/{mod,pool}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Standalone `CompactCache` (56-byte inline entry) and its `CacheOverflowPool` slab.

Ported subset of upstream `cache/mod.rs` and `cache/pool.rs`: `new`, `get`, `store`, `clear`,
`clear_final`, `invalidate_for_style_restore`, `strip_overflow_measures`, `is_empty`,
`final_first_baseline`, `final_overflow_rect` and the pool's `live_count` / `capacity`. The keys
are shared with `rune_layout.cache` (port of `cache/key.rs`). Not ported: `may_hit`, OOF remapping,
parked cold finals and overflow snapshots (they serve store parking and partial-commit undo).
The port's `LayoutOutput` has no last baseline, so the cold final holds none.
The store still uses `rune_layout.cache.LayoutCache`, which behaves the same per node.
"""
from std.memory import bitcast
from rune_layout.geom import Opt, Sz, Rc
from rune_layout.types import LayoutInput, LayoutOutput, OofCandidate, CollapsibleMarginSet, RunMode
from rune_layout.cache import (
    CACHE_SIZE,
    NON_SIGN_BITS,
    cache_mode,
    compute_cache_slot,
    key_from_input,
    _size_valid_for,
)

comptime INLINE_MEASURES = 1
comptime OVERFLOW_MEASURES = CACHE_SIZE - INLINE_MEASURES

comptime NO_OVERFLOW: UInt32 = 0xFFFFFFFF
"""Sentinel slab index indicating no overflow entry in a `CacheOverflowPool`."""

comptime MEASURE_MASK_BITS: UInt32 = (UInt32(1) << UInt32(CACHE_SIZE)) - 1
comptime FINAL_VALID_BIT: UInt32 = UInt32(1) << UInt32(CACHE_SIZE)
comptime VALID_BITS_MASK: UInt32 = MEASURE_MASK_BITS | FINAL_VALID_BIT
comptime M0_BUCKET_SHIFT: UInt32 = UInt32(CACHE_SIZE) + 1
comptime M0_BUCKET_MASK: UInt32 = UInt32(0xF) << M0_BUCKET_SHIFT
comptime FINAL_KD_SOME_SHIFT: UInt32 = M0_BUCKET_SHIFT + 4
comptime MODE_SHIFT: UInt32 = 23
comptime M0_DEF_SHIFT: UInt32 = 26
comptime FINAL_OVERFLOW_BR_EQ_SIZE_BIT: UInt32 = UInt32(1) << 28
comptime FINAL_DEF_SHIFT: UInt32 = 30

comptime COLD_ONLY_BIT: UInt32 = UInt32(1) << 31
comptime COLD_IDX_MASK: UInt32 = ~COLD_ONLY_BIT

comptime CANON_F32_NAN_BITS: UInt32 = 0x7FC00000


def _nan() -> Float32:
    return bitcast[DType.float32](CANON_F32_NAN_BITS)


def _fbits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)



def _is_cold_only(handle: UInt32) -> Bool:
    return handle != NO_OVERFLOW and (handle & COLD_ONLY_BIT) != 0


def _margin_is_zero(m: CollapsibleMarginSet) -> Bool:
    return m.positive == 0.0 and m.negative == 0.0


@fieldwise_init
struct CompactMeasureEntry(Copyable, ImplicitlyCopyable):
    var kd_available_space: UInt64
    var parent_size: UInt64
    var size: Sz

    @staticmethod
    def zero() -> CompactMeasureEntry:
        return CompactMeasureEntry(0, 0, Sz(0.0, 0.0))


@fieldwise_init
struct CompactFinalEntry(Copyable, ImplicitlyCopyable):
    var kd_available_space: UInt64
    var parent_size: UInt64
    var size: Sz
    var baseline_first: Float32
    var meta: UInt32

    @staticmethod
    def zero() -> CompactFinalEntry:
        return CompactFinalEntry(0, 0, Sz(0.0, 0.0), _nan(), 0)


struct ColdFinalOutput(Copyable):
    var overflow_lt_x: Float32
    var overflow_lt_y: Float32
    var overflow_br: Sz
    var top_margin: CollapsibleMarginSet
    var bottom_margin: CollapsibleMarginSet
    var margins_can_collapse_through: Bool
    var oof_candidates: List[OofCandidate]

    def __init__(out self, out_: LayoutOutput):
        var r = out_.scrollable_overflow_rect
        self.overflow_lt_x = r.left
        self.overflow_lt_y = r.top
        self.overflow_br = Sz(r.right, r.bottom)
        self.top_margin = out_.top_margin
        self.bottom_margin = out_.bottom_margin
        self.margins_can_collapse_through = out_.margins_can_collapse_through
        self.oof_candidates = out_.oof_candidates.copy()


struct CacheOverflow(Copyable):
    var measures: List[CompactMeasureEntry]  # OVERFLOW_MEASURES entries
    var kd_defs: UInt32
    var cold_final: Optional[ColdFinalOutput]

    def __init__(out self):
        self.measures = List[CompactMeasureEntry](length=OVERFLOW_MEASURES, fill=CompactMeasureEntry.zero())
        self.kd_defs = 0
        self.cold_final = None


struct CacheOverflowPool(Movable):
    """Recycled slab of `CacheOverflow` entries plus a compact slab for cold-final-only slots
    (handles tagged with the high bit)."""

    var entries: List[CacheOverflow]
    var free: List[UInt32]
    var cold_finals: List[Optional[ColdFinalOutput]]
    var cold_free: List[UInt32]

    def __init__(out self):
        self.entries = List[CacheOverflow]()
        self.free = List[UInt32]()
        self.cold_finals = List[Optional[ColdFinalOutput]]()
        self.cold_free = List[UInt32]()

    def live_count(self) -> Int:
        return max(len(self.entries) - len(self.free), 0) + max(len(self.cold_finals) - len(self.cold_free), 0)

    def capacity(self) -> Int:
        return self.entries.capacity + self.cold_finals.capacity

    def alloc(mut self) -> UInt32:
        if len(self.free) > 0:
            var idx = self.free.pop()
            self.entries[Int(idx)] = CacheOverflow()
            return idx
        var idx = UInt32(len(self.entries))
        self.entries.append(CacheOverflow())
        return idx

    def _alloc_cold(mut self, var cold: ColdFinalOutput) -> UInt32:
        if len(self.cold_free) > 0:
            var idx = self.cold_free.pop()
            self.cold_finals[Int(idx)] = Optional[ColdFinalOutput](cold^)
            return idx | COLD_ONLY_BIT
        var idx = UInt32(len(self.cold_finals))
        self.cold_finals.append(Optional[ColdFinalOutput](cold^))
        return idx | COLD_ONLY_BIT

    def has_full(self, handle: UInt32) -> Bool:
        return handle != NO_OVERFLOW and not _is_cold_only(handle)

    def has_cold_final(self, handle: UInt32) -> Bool:
        if handle == NO_OVERFLOW:
            return False
        if _is_cold_only(handle):
            return Bool(self.cold_finals[Int(handle & COLD_IDX_MASK)])
        return Bool(self.entries[Int(handle)].cold_final)

    def cold_final(self, handle: UInt32) -> ColdFinalOutput:
        """Precondition: `has_cold_final(handle)`."""
        if _is_cold_only(handle):
            return self.cold_finals[Int(handle & COLD_IDX_MASK)].value().copy()
        return self.entries[Int(handle)].cold_final.value().copy()

    def set_cold_final(mut self, mut handle: UInt32, var cold: ColdFinalOutput):
        var h = handle
        if h == NO_OVERFLOW:
            handle = self._alloc_cold(cold^)
        elif _is_cold_only(h):
            self.cold_finals[Int(h & COLD_IDX_MASK)] = Optional[ColdFinalOutput](cold^)
        else:
            self.entries[Int(h)].cold_final = Optional[ColdFinalOutput](cold^)

    def clear_cold_final(mut self, mut handle: UInt32, has_overflow_measures: Bool):
        var h = handle
        if h == NO_OVERFLOW:
            return
        if _is_cold_only(h):
            self.release(handle)
        else:
            self.entries[Int(h)].cold_final = None
            if not has_overflow_measures:
                self.release(handle)

    def ensure_full(mut self, mut handle: UInt32) -> UInt32:
        """Returns the full-entry index for `handle`, allocating (and moving a cold final) as needed."""
        var h = handle
        if h == NO_OVERFLOW:
            var idx = self.alloc()
            handle = idx
            return idx
        if _is_cold_only(h):
            var cold_idx = h & COLD_IDX_MASK
            var cold = self.cold_finals[Int(cold_idx)].copy()
            self.cold_finals[Int(cold_idx)] = None
            self.cold_free.append(cold_idx)
            var idx = self.alloc()
            self.entries[Int(idx)].cold_final = cold^
            handle = idx
            return idx
        return h

    def strip_measures(mut self, mut handle: UInt32):
        var h = handle
        if h == NO_OVERFLOW or _is_cold_only(h):
            return
        self.entries[Int(h)].kd_defs = 0
        if self.entries[Int(h)].cold_final:
            var cold = self.entries[Int(h)].cold_final.take()
            self.entries[Int(h)].cold_final = None
            self.free.append(h)
            handle = self._alloc_cold(cold^)
        else:
            self.release(handle)

    def release(mut self, mut handle: UInt32):
        var h = handle
        if h == NO_OVERFLOW:
            return
        handle = NO_OVERFLOW
        if _is_cold_only(h):
            var idx = h & COLD_IDX_MASK
            self.cold_finals[Int(idx)] = None
            self.cold_free.append(idx)
        else:
            self.entries[Int(h)].kd_defs = 0
            self.entries[Int(h)].cold_final = None
            self.free.append(h)


struct CompactCache(Copyable, ImplicitlyCopyable):
    """Compact per-node layout cache (56 B inline: `final_entry` + `m0`)."""

    var final_entry: CompactFinalEntry
    var m0: CompactMeasureEntry

    def __init__(out self):
        self.final_entry = CompactFinalEntry.zero()
        self.m0 = CompactMeasureEntry.zero()

    def _m0_kd_def(self) -> UInt8:
        return UInt8((self.final_entry.meta >> M0_DEF_SHIFT) & 0b11)

    def _final_kd_def(self) -> UInt8:
        return UInt8((self.final_entry.meta >> FINAL_DEF_SHIFT) & 0b11)

    def _final_kd_some(self) -> UInt8:
        return UInt8((self.final_entry.meta >> FINAL_KD_SOME_SHIFT) & 0b11)

    def _m0_bucket(self) -> Int:
        return Int((self.final_entry.meta >> M0_BUCKET_SHIFT) & 0xF)

    @staticmethod
    def _overflow_index(bucket: Int, m0_b: Int) -> Int:
        return bucket if bucket < m0_b else bucket - 1

    def _overflow_measure_bits(self) -> UInt32:
        var m = self.final_entry.meta & MEASURE_MASK_BITS
        if m == 0:
            return 0
        return m & ~(UInt32(1) << UInt32(self._m0_bucket()))

    def _mode(self) -> UInt8:
        return UInt8((self.final_entry.meta >> MODE_SHIFT) & 0x7)

    def _set_mode(mut self, mode: UInt8):
        self.final_entry.meta = (self.final_entry.meta & ~(UInt32(0x7) << MODE_SHIFT)) | (
            UInt32(mode & 0x7) << MODE_SHIFT
        )

    def get(mut self, overflow: UInt32, pool: CacheOverflowPool, input: LayoutInput) -> Optional[LayoutOutput]:
        return self.get_masked(overflow, pool, input, False, False)

    def get_masked(
        mut self,
        overflow: UInt32,
        pool: CacheOverflowPool,
        input: LayoutInput,
        ignore_parent_w: Bool,
        ignore_parent_h: Bool,
    ) -> Optional[LayoutOutput]:
        var meta = self.final_entry.meta
        if (meta & VALID_BITS_MASK) == 0 or self._mode() != cache_mode(input):
            return None
        if input.run_mode == RunMode.PerformLayout:
            if (meta & FINAL_VALID_BIT) == 0:
                return None
            var key = key_from_input(input, ignore_parent_w, ignore_parent_h)
            if not key.ok:
                return None
            if (
                self.final_entry.kd_available_space != key.kd_avs
                or self.final_entry.parent_size != key.parent
                or self._final_kd_def() != key.kd_def
                or self._final_kd_some() != key.kd_some
            ):
                return None
            var by0 = self.final_entry.baseline_first
            var bl = Opt.none() if by0 != by0 else Opt.of(by0)
            if pool.has_cold_final(overflow):
                var c = pool.cold_final(overflow)
                var out = LayoutOutput.from_sizes_and_baselines(
                    self.final_entry.size,
                    Rc(c.overflow_lt_x, c.overflow_br.width, c.overflow_lt_y, c.overflow_br.height),
                    bl,
                )
                out.top_margin = c.top_margin
                out.bottom_margin = c.bottom_margin
                out.margins_can_collapse_through = c.margins_can_collapse_through
                out.oof_candidates = c.oof_candidates.copy()
                return out^
            var br = self.final_entry.size if (meta & FINAL_OVERFLOW_BR_EQ_SIZE_BIT) != 0 else Sz(0.0, 0.0)
            return LayoutOutput.from_sizes_and_baselines(self.final_entry.size, Rc(0.0, br.width, 0.0, br.height), bl)
        if input.run_mode == RunMode.ComputeSize:
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            if (meta & (UInt32(1) << UInt32(bucket))) == 0:
                return None
            var key = key_from_input(input, ignore_parent_w, ignore_parent_h)
            if not key.ok:
                return None
            var m0_b = self._m0_bucket()
            var e: CompactMeasureEntry
            var kd_def: UInt8
            if bucket == m0_b:
                e = self.m0
                kd_def = self._m0_kd_def()
            else:
                if not pool.has_full(overflow):
                    return None
                ref ov = pool.entries[Int(overflow)]
                var ov_idx = Self._overflow_index(bucket, m0_b)
                e = ov.measures[ov_idx]
                kd_def = UInt8((ov.kd_defs >> UInt32(ov_idx * 2)) & 0b11)
            if (
                e.kd_available_space == key.kd_avs
                and kd_def == key.kd_def
                and (e.parent_size & NON_SIGN_BITS) == (key.parent & NON_SIGN_BITS)
                and _size_valid_for(e.parent_size, key.parent)
            ):
                return LayoutOutput.from_outer_size(e.size)
            return None
        return None

    def store(mut self, mut overflow: UInt32, mut pool: CacheOverflowPool, input: LayoutInput, layout_output: LayoutOutput):
        self.store_masked(overflow, pool, input, layout_output, False, False)

    def store_masked(
        mut self,
        mut overflow: UInt32,
        mut pool: CacheOverflowPool,
        input: LayoutInput,
        layout_output: LayoutOutput,
        ignore_parent_w: Bool,
        ignore_parent_h: Bool,
    ):
        if input.run_mode == RunMode.PerformHiddenLayout:
            return
        var key = key_from_input(input, ignore_parent_w, ignore_parent_h)
        if not key.ok:
            if input.run_mode == RunMode.PerformLayout:
                # Drop any prior final entry across modes so `positive -> negative -> positive`
                # layout cannot reuse a stale hit after child boxes were overwritten.
                self.clear_final(overflow, pool)
            return
        var mode = cache_mode(input)
        if self._mode() != mode:
            _ = self.clear(overflow, pool)
            self._set_mode(mode)
        if input.run_mode == RunMode.PerformLayout:
            comptime FINAL_META_CLEAR: UInt32 = (
                (UInt32(0b11) << FINAL_DEF_SHIFT) | (UInt32(0b11) << FINAL_KD_SOME_SHIFT) | FINAL_OVERFLOW_BR_EQ_SIZE_BIT
            )
            var r = layout_output.scrollable_overflow_rect
            var br_is_zero = _fbits(r.right) == 0 and _fbits(r.bottom) == 0
            var br_eq_size = _fbits(r.right) == _fbits(layout_output.size.width) and _fbits(r.bottom) == _fbits(
                layout_output.size.height
            )
            var meta = (
                (self.final_entry.meta & ~FINAL_META_CLEAR)
                | FINAL_VALID_BIT
                | (UInt32(key.kd_def & 0b11) << FINAL_DEF_SHIFT)
                | (UInt32(key.kd_some & 0b11) << FINAL_KD_SOME_SHIFT)
            )
            if br_eq_size:
                meta |= FINAL_OVERFLOW_BR_EQ_SIZE_BIT
            var fb = layout_output.first_baseline
            var b = fb.v if (fb.s and fb.v == fb.v) else _nan()
            self.final_entry = CompactFinalEntry(key.kd_avs, key.parent, layout_output.size, b, meta)
            var needs_cold = (
                _fbits(r.left) != 0
                or _fbits(r.top) != 0
                or (not br_is_zero and not br_eq_size)
                or layout_output.margins_can_collapse_through
                or not _margin_is_zero(layout_output.top_margin)
                or not _margin_is_zero(layout_output.bottom_margin)
                or len(layout_output.oof_candidates) > 0
            )
            if needs_cold:
                pool.set_cold_final(overflow, ColdFinalOutput(layout_output))
            elif overflow != NO_OVERFLOW:
                pool.clear_cold_final(overflow, self._overflow_measure_bits() != 0)
        elif input.run_mode == RunMode.ComputeSize:
            if (
                layout_output.margins_can_collapse_through
                or not _margin_is_zero(layout_output.top_margin)
                or not _margin_is_zero(layout_output.bottom_margin)
            ):
                return
            var bucket = compute_cache_slot(input.known_dimensions, input.available_space)
            var new_entry = CompactMeasureEntry(key.kd_avs, key.parent, layout_output.size)
            var meta = self.final_entry.meta
            var measure_mask = meta & MEASURE_MASK_BITS
            var m0_b = Int((meta >> M0_BUCKET_SHIFT) & 0xF)
            if measure_mask == 0 or bucket == m0_b:
                self.m0 = new_entry
                self.final_entry.meta = (
                    (meta & ~(M0_BUCKET_MASK | (UInt32(0b11) << M0_DEF_SHIFT)))
                    | ((UInt32(bucket) & 0xF) << M0_BUCKET_SHIFT)
                    | (UInt32(key.kd_def & 0b11) << M0_DEF_SHIFT)
                    | (UInt32(1) << UInt32(bucket))
                )
            else:
                var idx = Int(pool.ensure_full(overflow))
                var ov_idx = Self._overflow_index(bucket, m0_b)
                var shift = UInt32(ov_idx * 2)
                ref ov = pool.entries[idx]
                ov.kd_defs = (ov.kd_defs & ~(UInt32(0b11) << shift)) | (UInt32(key.kd_def & 0b11) << shift)
                ov.measures[ov_idx] = new_entry
                self.final_entry.meta |= UInt32(1) << UInt32(bucket)

    def clear(mut self, mut overflow: UInt32, mut pool: CacheOverflowPool) -> Bool:
        """Drops every entry (the mode bits survive). Returns True when it cleared something
        (upstream `ClearState::Cleared`), False when it was already empty."""
        if overflow != NO_OVERFLOW:
            pool.release(overflow)
        if (self.final_entry.meta & VALID_BITS_MASK) == 0:
            return False
        self.final_entry.meta &= UInt32(0x7) << MODE_SHIFT
        return True

    def clear_final(mut self, mut overflow: UInt32, mut pool: CacheOverflowPool):
        self.final_entry.meta &= ~FINAL_VALID_BIT
        if overflow != NO_OVERFLOW:
            pool.clear_cold_final(overflow, self._overflow_measure_bits() != 0)

    def invalidate_for_style_restore(mut self, mut overflow: UInt32, mut pool: CacheOverflowPool):
        self.final_entry.meta &= ~(MEASURE_MASK_BITS | M0_BUCKET_MASK)
        self.strip_overflow_measures(overflow, pool)
        self.final_entry.parent_size = 0

    def strip_overflow_measures(mut self, mut overflow: UInt32, mut pool: CacheOverflowPool):
        if overflow == NO_OVERFLOW:
            return
        var m = self.final_entry.meta & MEASURE_MASK_BITS
        if m != 0:
            var keep = UInt32(1) << UInt32(self._m0_bucket())
            self.final_entry.meta = (self.final_entry.meta & ~MEASURE_MASK_BITS) | (m & keep)
        else:
            self.final_entry.meta &= ~M0_BUCKET_MASK
        pool.strip_measures(overflow)

    def is_empty(self) -> Bool:
        return (self.final_entry.meta & VALID_BITS_MASK) == 0

    def final_first_baseline(self) -> Opt:
        if (self.final_entry.meta & FINAL_VALID_BIT) == 0:
            return Opt.none()
        var b = self.final_entry.baseline_first
        return Opt.none() if b != b else Opt.of(b)

    def final_overflow_rect(self, overflow: UInt32, pool: CacheOverflowPool) -> Rc:
        if (self.final_entry.meta & FINAL_VALID_BIT) == 0:
            return Rc(0.0, 0.0, 0.0, 0.0)
        if pool.has_cold_final(overflow):
            var c = pool.cold_final(overflow)
            return Rc(c.overflow_lt_x, c.overflow_br.width, c.overflow_lt_y, c.overflow_br.height)
        if (self.final_entry.meta & FINAL_OVERFLOW_BR_EQ_SIZE_BIT) != 0:
            return Rc(0.0, self.final_entry.size.width, 0.0, self.final_entry.size.height)
        return Rc(0.0, 0.0, 0.0, 0.0)
