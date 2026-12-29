# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline/diagram/entries.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Keyed lookup, insertion, and eviction for compiled, resident, and rejected paths.

This file also carries the `DiagramPathCache` struct and its record types (`diagram.rs` defines
them; the methods live here as in upstream's `entries.rs`), so the diagram `mod.mojo` can import
them without a cycle.

Deviations (correctness-only rule):
- Upstream's HashMaps (`index`, `residents`, `rejected_index`) are linear scans over the
  bounded Lists. `DiagramPathKey` has no hash in this port, and the bounds (256 compiled entries,
  2048 residents, 256 rejections) keep the scans cheap. Lookups give the same answers.
- Upstream's `FxHasher` for `contour_hash` and the 2x-hysteresis `shrink_to` calls are not
  needed: Lists here hold no spare capacity to trim.
- Heap accounting uses the element counts times fixed per-element sizes (`CACHED_ENTRY_BYTES`
  and friends) instead of `size_of` and capacities. It is monotone in the same inputs, so the
  byte and entry caps behave as upstream's do.
- The gauge (`procwatch::Lease`) is `CacheLease` from `atlas/cache_gauge.mojo`.
"""
from rune_shape.shape_diagram import (
    DiagramPathKey, DiagramPathSpec, PathBudget, PathCommand, canonical_f32_bits,
    FB_EMPTY_PATH, FB_NON_FINITE_GEOMETRY, FB_OPEN_CONTOUR, FB_SELF_INTERSECTING,
    FB_TOTAL_CURVE_BUDGET, FB_BAND_CURVE_BUDGET, FB_RECORD_OFFSET_OVERFLOW,
)
from rune_text_raster.outline.build.mod import Texel, V4
from rune_text_raster.atlas.cache_gauge import CacheLease

comptime DEFAULT_DIAGRAM_CACHE_MAX_ENTRIES: Int = 256
comptime DEFAULT_DIAGRAM_CACHE_MAX_BYTES: Int = 2 * 1024 * 1024
comptime DEFAULT_DIAGRAM_MAX_RESIDENTS: Int = 2048
comptime DEFAULT_MAX_DIAGRAM_STORE_TEXELS: Int = 131072
comptime MAX_REJECTED_ENTRIES: Int = 256
comptime CACHED_ENTRY_BYTES: Int = 128
comptime RESIDENT_ENTRY_BYTES: Int = 96
comptime REJECTED_ENTRY_BYTES: Int = 64
comptime COMMAND_HEAP_BYTES: Int = 40
comptime TEXEL_HEAP_BYTES: Int = 16
comptime FNV_OFFSET: UInt64 = 0xCBF29CE484222325
comptime FNV_PRIME: UInt64 = 0x00000100000001B3


@fieldwise_init
struct DiagramBuildStats(Copyable, ImplicitlyCopyable):
    """Band, curve and texel counts verified against the compiling `PathBudget`."""
    var band_count: Int
    var total_curves: Int
    var max_curves_in_band: Int
    var texel_count: Int


@fieldwise_init
struct CompiledDiagramPath(Copyable, Movable):
    """A compiled, budget-verified analytic outline record ready to upload into the store."""
    var texels: List[Texel]
    var bbox: V4
    var stats: DiagramBuildStats

    def heap_bytes(self) -> Int:
        return len(self.texels) * TEXEL_HEAP_BYTES


@fieldwise_init
struct CachedEntry(Copyable, Movable):
    var key: DiagramPathKey
    var spec: DiagramPathSpec
    var texels: List[Texel]
    var bbox: V4
    var stats: DiagramBuildStats
    var last_used: Int
    var bytes: Int
    var payload_bytes: Int


@fieldwise_init
struct ResidentRecord(Copyable, Movable):
    """Current-generation residency handle kept apart from `CachedEntry`, so evicting CPU
    texels does not lose the live record handle in the outline store."""
    var key: DiagramPathKey
    var generation: Int
    var record: UInt32
    var bbox: V4
    var stats: DiagramBuildStats
    var spec: DiagramPathSpec


@fieldwise_init
struct ResidentHit(Copyable, Movable):
    var record: UInt32
    var bbox: V4
    var stats: DiagramBuildStats


@fieldwise_init
struct RejectKey(Copyable, ImplicitlyCopyable):
    var path: DiagramPathKey
    var secondary_hash: UInt64
    var command_len: Int


@fieldwise_init
struct BudgetSig(Copyable, ImplicitlyCopyable):
    var max_total: Int
    var max_band: Int
    var max_texels: Int


@fieldwise_init
struct RejectedEntry(Copyable, ImplicitlyCopyable):
    """`budget_dependent` false for geometry-intrinsic failures; otherwise `sig` is the budget
    the failure was measured against."""
    var key: RejectKey
    var reason: Int
    var budget_dependent: Bool
    var sig: BudgetSig
    var last_used: Int


def same_path_key(a: DiagramPathKey, b: DiagramPathKey) -> Bool:
    return (
        a.fill_rule == b.fill_rule and a.contour_hash == b.contour_hash
        and a.tolerance_bits == b.tolerance_bits
    )


def same_commands(a: List[PathCommand], b: List[PathCommand]) -> Bool:
    """Exact command-slice equality (the collision guard for every keyed lookup)."""
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not (a[i] == b[i]):
            return False
    return True


def budget_sig(budget: PathBudget) -> BudgetSig:
    return BudgetSig(budget.max_total_curves, budget.max_curves_per_band, budget.effective_max_record_texels())


def _same_sig(a: BudgetSig, b: BudgetSig) -> Bool:
    return a.max_total == b.max_total and a.max_band == b.max_band and a.max_texels == b.max_texels


def _same_reject_key(a: RejectKey, b: RejectKey) -> Bool:
    return (
        same_path_key(a.path, b.path) and a.secondary_hash == b.secondary_hash
        and a.command_len == b.command_len
    )


def _mix(h: UInt64, v: UInt64, nbytes: Int) -> UInt64:
    """FNV-1a over the low `nbytes` bytes of `v`, little-endian."""
    var out = h
    for i in range(nbytes):
        out = out ^ ((v >> UInt64(8 * i)) & UInt64(0xFF))
        out = out * FNV_PRIME
    return out


def reject_key(spec: DiagramPathSpec) -> RejectKey:
    """Independent 64-bit FNV-1a digest over the spec's commands, so the negative cache
    identifies a rejected path without retaining large caller command buffers."""
    var h = FNV_OFFSET
    var n = len(spec.commands)
    h = _mix(h, UInt64(n), 8)
    for i in range(n):
        var cmd = spec.commands[i]
        h = _mix(h, UInt64(cmd.kind + 1), 1)
        for k in range(cmd.point_count()):
            var p = cmd.point(k)
            h = _mix(h, UInt64(canonical_f32_bits(p[0])), 4)
            h = _mix(h, UInt64(canonical_f32_bits(p[1])), 4)
    return RejectKey(spec.key(), h, n)


def _reject_cacheable(reason: Int) -> Int:
    """0 for geometry-intrinsic rejections, 1 for budget-dependent ones, -1 when not cacheable."""
    if reason == FB_EMPTY_PATH or reason == FB_NON_FINITE_GEOMETRY or reason == FB_OPEN_CONTOUR or reason == FB_SELF_INTERSECTING:
        return 0
    if reason == FB_TOTAL_CURVE_BUDGET or reason == FB_BAND_CURVE_BUDGET or reason == FB_RECORD_OFFSET_OVERFLOW:
        return 1
    return -1


def _entry_sizes(spec: DiagramPathSpec, compiled: CompiledDiagramPath) -> Tuple[Int, Int]:
    """(entry bytes, payload bytes) for one cached record."""
    var payload = compiled.heap_bytes() + len(spec.commands) * COMMAND_HEAP_BYTES
    return (CACHED_ENTRY_BYTES + payload, payload)


struct DiagramPathCache(Movable):
    """Bounded LRU cache of compiled diagram path records, a bounded current-generation residency
    table, and a bounded negative rejection cache."""
    var entries: List[CachedEntry]
    var entry_keys: List[DiagramPathKey]
    var residents: List[ResidentRecord]
    var resident_keys: List[DiagramPathKey]
    var rejected: List[RejectedEntry]
    var used_bytes: Int
    var used_payload: Int
    var cap_entries: Int
    var cap_bytes: Int
    var cap_residents: Int
    var clock: Int
    var n_hits: Int
    var n_misses: Int
    var n_evictions: Int
    var n_negative_hits: Int
    var gauge: CacheLease

    def __init__(out self, max_entries: Int, max_bytes: Int):
        """An empty cache with explicit entry and byte ceilings (0 bytes accounted)."""
        self.entries = List[CachedEntry]()
        self.entry_keys = List[DiagramPathKey]()
        self.residents = List[ResidentRecord]()
        self.resident_keys = List[DiagramPathKey]()
        self.rejected = List[RejectedEntry]()
        self.used_bytes = 0
        self.used_payload = 0
        self.cap_entries = max_entries
        self.cap_bytes = max_bytes
        self.cap_residents = DEFAULT_DIAGRAM_MAX_RESIDENTS
        self.clock = 0
        self.n_hits = 0
        self.n_misses = 0
        self.n_evictions = 0
        self.n_negative_hits = 0
        self.gauge = CacheLease()

    def sync_gauge(mut self):
        var total = (
            self.used_payload + len(self.entries) * CACHED_ENTRY_BYTES
            + len(self.residents) * RESIDENT_ENTRY_BYTES + len(self.rejected) * REJECTED_ENTRY_BYTES
        )
        self.gauge.set(total)

    def len(self) -> Int:
        return len(self.entries)

    def is_empty(self) -> Bool:
        return len(self.entries) == 0

    def resident_len(self) -> Int:
        return len(self.residents)

    def max_residents(self) -> Int:
        return self.cap_residents

    def rejected_len(self) -> Int:
        return len(self.rejected)

    def bytes(self) -> Int:
        return self.used_bytes

    def gauge_bytes(self) -> Int:
        return self.gauge.bytes()

    def max_entries(self) -> Int:
        return self.cap_entries

    def max_bytes(self) -> Int:
        return self.cap_bytes

    def hits(self) -> Int:
        return self.n_hits

    def misses(self) -> Int:
        return self.n_misses

    def evictions(self) -> Int:
        return self.n_evictions

    def negative_hits(self) -> Int:
        return self.n_negative_hits

    def _find_entry(self, key: DiagramPathKey) -> Int:
        for i in range(len(self.entry_keys)):
            if same_path_key(self.entry_keys[i], key):
                return i
        return -1

    def _find_resident(self, key: DiagramPathKey) -> Int:
        for i in range(len(self.resident_keys)):
            if same_path_key(self.resident_keys[i], key):
                return i
        return -1

    def _find_rejected(self, key: RejectKey) -> Int:
        for i in range(len(self.rejected)):
            if _same_reject_key(self.rejected[i].key, key):
                return i
        return -1

    def contains(self, spec: DiagramPathSpec) -> Bool:
        """Whether `spec` is cached with a matching command slice (without updating LRU)."""
        var idx = self._find_entry(spec.key())
        return idx >= 0 and same_commands(self.entries[idx].spec.commands, spec.commands)

    def can_cache(self, spec: DiagramPathSpec, compiled: CompiledDiagramPath) -> Bool:
        """Whether `compiled` fits the entry and byte caps. Checked before texels are uploaded
        into the store, so an uncacheable path never leaves orphaned texels."""
        if self.cap_entries == 0:
            return False
        var sizes = _entry_sizes(spec, compiled)
        return sizes[0] <= self.cap_bytes

    def can_track_resident(self, spec: DiagramPathSpec) -> Bool:
        """Whether a new current-generation residency handle for `spec` fits under the cap."""
        if self.cap_residents == 0:
            return False
        return len(self.residents) < self.cap_residents or self._find_resident(spec.key()) >= 0

    def resident_record(self, spec: DiagramPathSpec, generation: Int) -> Optional[UInt32]:
        """The resident store record for `spec` at `generation`, if tracked."""
        var idx = self._find_resident(spec.key())
        if idx < 0:
            return None
        if self.residents[idx].generation == generation and same_commands(self.residents[idx].spec.commands, spec.commands):
            return Optional[UInt32](self.residents[idx].record)
        return None

    def lookup_resident(mut self, spec: DiagramPathSpec, generation: Int) -> Optional[ResidentHit]:
        """A live current-generation residency handle (survives CPU LRU eviction); touches the
        compiled LRU entry when it is still cached."""
        var key = spec.key()
        var idx = self._find_resident(key)
        if idx < 0:
            return None
        if self.residents[idx].generation != generation or not same_commands(self.residents[idx].spec.commands, spec.commands):
            return None
        self.clock += 1
        self.n_hits += 1
        var e = self._find_entry(key)
        if e >= 0 and same_commands(self.entries[e].spec.commands, spec.commands):
            self.entries[e].last_used = self.clock
        return ResidentHit(self.residents[idx].record, self.residents[idx].bbox, self.residents[idx].stats)

    def record_resident(
        mut self, spec: DiagramPathSpec, generation: Int, record: UInt32, bbox: V4, stats: DiagramBuildStats,
    ):
        """Records a newly uploaded current-generation handle."""
        if not self.can_track_resident(spec):
            return
        var key = spec.key()
        var rec = ResidentRecord(key, generation, record, bbox, stats, spec.copy())
        var idx = self._find_resident(key)
        if idx >= 0:
            self.residents[idx] = rec^
        else:
            self.residents.append(rec^)
            self.resident_keys.append(key)
        self.sync_gauge()

    def clear_residents(mut self):
        """Clears residency handles when the outline store resets its texels."""
        if len(self.residents) > 0:
            self.residents = List[ResidentRecord]()
            self.resident_keys = List[DiagramPathKey]()
            self.sync_gauge()

    def lookup_rejected(mut self, spec: DiagramPathSpec, budget: PathBudget) -> Optional[Int]:
        """A cached rejection matching `spec` under `budget`, as its reason code."""
        if len(self.rejected) == 0:
            return None
        var key = reject_key(spec)
        var idx = self._find_rejected(key)
        if idx < 0:
            return None
        var entry = self.rejected[idx]
        var sig = budget_sig(budget)
        if entry.budget_dependent and not _same_sig(entry.sig, sig):
            return None
        self.clock += 1
        entry.last_used = self.clock
        self.rejected[idx] = entry
        self.n_negative_hits += 1
        return Optional[Int](entry.reason)

    def insert_rejected(mut self, spec: DiagramPathSpec, reason: Int, budget: PathBudget):
        """Records a compile-time rejection by fingerprint, capped at `MAX_REJECTED_ENTRIES`."""
        var kind = _reject_cacheable(reason)
        if kind < 0:
            return
        var key = reject_key(spec)
        var sig = budget_sig(budget)
        self.clock += 1
        var idx = self._find_rejected(key)
        if idx >= 0:
            self.rejected[idx] = RejectedEntry(key, reason, kind == 1, sig, self.clock)
            return
        if len(self.rejected) >= MAX_REJECTED_ENTRIES:
            var oldest = 0
            for i in range(len(self.rejected)):
                if self.rejected[i].last_used < self.rejected[oldest].last_used:
                    oldest = i
            var last = len(self.rejected) - 1
            if oldest != last:
                self.rejected[oldest] = self.rejected[last]
            _ = self.rejected.pop()
        self.rejected.append(RejectedEntry(key, reason, kind == 1, sig, self.clock))
        self.sync_gauge()

    def _clear_rejected_for(mut self, spec: DiagramPathSpec):
        if len(self.rejected) == 0:
            return
        var idx = self._find_rejected(reject_key(spec))
        if idx < 0:
            return
        var last = len(self.rejected) - 1
        if idx != last:
            self.rejected[idx] = self.rejected[last]
        _ = self.rejected.pop()

    def lookup_compiled_index(mut self, spec: DiagramPathSpec) -> Int:
        """Touches the compiled CPU entry for `spec` and returns its index in `entries`, or -1.
        Used to re-upload texels after a store reset."""
        var idx = self._find_entry(spec.key())
        if idx < 0 or not same_commands(self.entries[idx].spec.commands, spec.commands):
            return -1
        self.clock += 1
        self.n_hits += 1
        self.entries[idx].last_used = self.clock
        return idx

    def note_miss(mut self):
        self.n_misses += 1

    def _remove_index(mut self, idx: Int, count_eviction: Bool):
        var removed_bytes = self.entries[idx].bytes
        var removed_payload = self.entries[idx].payload_bytes
        var last = len(self.entries) - 1
        if idx != last:
            self.entries[idx] = self.entries[last].copy()
            self.entry_keys[idx] = self.entry_keys[last]
        _ = self.entries.pop()
        _ = self.entry_keys.pop()
        self.used_bytes = max(self.used_bytes - removed_bytes, 0)
        self.used_payload = max(self.used_payload - removed_payload, 0)
        if count_eviction:
            self.n_evictions += 1

    def evict_lru(mut self) -> Bool:
        """Evicts the least-recently-used compiled entry; False when there is none."""
        if len(self.entries) == 0:
            return False
        var oldest = 0
        for i in range(len(self.entries)):
            if self.entries[i].last_used < self.entries[oldest].last_used:
                oldest = i
        self._remove_index(oldest, True)
        return True

    def insert_compiled(mut self, spec: DiagramPathSpec, var compiled: CompiledDiagramPath) -> Bool:
        """Inserts a compiled path under `spec.key()`, evicting LRU entries as needed. Returns False
        (leaving the caps intact) when this one entry exceeds `cap_bytes` or `cap_entries == 0`."""
        var sizes = _entry_sizes(spec, compiled)
        var entry_bytes = sizes[0]
        var payload = sizes[1]
        if self.cap_entries == 0 or entry_bytes > self.cap_bytes:
            return False
        self._clear_rejected_for(spec)
        var key = spec.key()
        var existing = self._find_entry(key)
        if existing >= 0:
            self._remove_index(existing, False)
        while len(self.entries) > 0 and (
            len(self.entries) >= self.cap_entries or self.used_bytes + entry_bytes > self.cap_bytes
        ):
            if not self.evict_lru():
                break
        self.clock += 1
        var bbox = compiled.bbox
        var stats = compiled.stats
        self.entries.append(
            CachedEntry(key, spec.copy(), compiled.texels.copy(), bbox, stats, self.clock, entry_bytes, payload)
        )
        self.entry_keys.append(key)
        self.used_bytes += entry_bytes
        self.used_payload += payload
        self.sync_gauge()
        return True

    def insert_compiled_and_resident(
        mut self, spec: DiagramPathSpec, var compiled: CompiledDiagramPath, generation: Int, record: UInt32,
    ):
        """Inserts into the CPU LRU and the current-generation residency table. The caller has
        already checked `can_cache`."""
        var bbox = compiled.bbox
        var stats = compiled.stats
        _ = self.insert_compiled(spec.copy(), compiled^)
        self.record_resident(spec, generation, record, bbox, stats)

    def set_max_residents(mut self, max_residents: Int):
        """Caps the current-generation resident handles; the oldest surplus is dropped."""
        self.cap_residents = max_residents
        if len(self.residents) > max_residents:
            var drop = len(self.residents) - max_residents
            var kept = List[ResidentRecord]()
            var kept_keys = List[DiagramPathKey]()
            for i in range(drop, len(self.residents)):
                kept.append(self.residents[i].copy())
                kept_keys.append(self.resident_keys[i])
            self.residents = kept^
            self.resident_keys = kept_keys^
            self.sync_gauge()

    def set_limits(mut self, max_entries: Int, max_bytes: Int):
        """Updates the entry and byte limits, evicting least-recently-used entries as needed."""
        self.cap_entries = max_entries
        self.cap_bytes = max_bytes
        while len(self.entries) > 0 and (len(self.entries) > self.cap_entries or self.used_bytes > self.cap_bytes):
            if not self.evict_lru():
                break
        self.sync_gauge()

    def trim_unused(mut self):
        """Drops the accounting of an empty cache (Lists hold no spare capacity to shrink)."""
        if len(self.entries) == 0:
            self.used_bytes = 0
            self.used_payload = 0
        self.sync_gauge()

    def trim_unused_for(mut self, generation: Int):
        """Prunes residency handles outside `generation`, then trims."""
        var kept = List[ResidentRecord]()
        var kept_keys = List[DiagramPathKey]()
        for i in range(len(self.residents)):
            if self.residents[i].generation == generation:
                kept.append(self.residents[i].copy())
                kept_keys.append(self.resident_keys[i])
        self.residents = kept^
        self.resident_keys = kept_keys^
        self.trim_unused()

    def release(mut self):
        """Drops every cached record, residency handle and negative entry."""
        self.entries = List[CachedEntry]()
        self.entry_keys = List[DiagramPathKey]()
        self.residents = List[ResidentRecord]()
        self.resident_keys = List[DiagramPathKey]()
        self.rejected = List[RejectedEntry]()
        self.used_bytes = 0
        self.used_payload = 0
        self.sync_gauge()
