# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/math/cache.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The bitmap cache behind display math, part 140.7 (first slice).

Ported here: the `Lru` arena (generic over the key), `Finished` (the finish count per source, minus
`retain`), `MathCache` (entries, eviction, `take_bitmaps`, `clear_failed`, `hit_borrowed`,
`is_rendered_styled`), `Rows` (waiting rows with their LRU, minus `version`'s closure) and the
constants of cache.rs.

Not ported here (each needs a later part, so it stays out of this file):
- `CACHE` (the process-wide `Mutex`), `RESTING_ALL`, `HAS_WAITING_RELOADS` and the reload queue
  (`WaitingReload`, `request_reload`, `finish_reload`, `pump_waiting_reloads`, `park_reload`,
  `defer_reload_if_resting`, `discard_if_resting`, `prune_waiting_reloads`, `drain_waiting_reloads_native`,
  `take_waiting_reloads`): they need `Pixels` reload hooks, the sandbox `enqueue_reload` (140.9) and
  `notify_clients` (140.8).
- `MATH_GAUGE` and the `gauge` lease (procwatch is not ported).
- `waiting` (the `Waiting` render queue, its `Color` is not ported) and `MathCache::waiting_reloads`.
- `Finished::retain` (takes a closure; Mojo 1.3 callers here need none yet).
- `Rows::version`'s closure: `Rows::version_with_gen` takes the `Finished` whose `advance` it uses.
- Capacity-based shrinking (`shrink_to`, `capacity()`): layout rule, no observable value here.

Deviations (Mojo 1.3):
- Maps are `Dict[String, _]` keyed by an unambiguous string encoding of the Rust key (`MathSrcKey`
  and `MathKey` do not implement `Hash`). Iteration order of Rust `HashMap` is not observable, so
  the dropped-order of `take_bitmaps` is not either; callers see the same totals.
- `Option<RenderedMath>` is `Optional[RenderedMath]`; `MathStatus.kind` is 0 Ready, 1 Pending, 2 Failed.
"""

from std.collections import Dict, Optional

from rune_kit_core.math.shared_types_140_6 import (
    BorrowedMathKey, MathKey, MathSrcKey, MathStatus, RenderedMath, merge_waiting, waiting_bytes,
)
from rune_image.pixels.mod import Pixels


comptime MAX_CACHE_ENTRIES: Int = 256
"""Cached entries (ready + failed) kept for rows that aren't showing them."""

comptime MAX_CACHE_BYTES: Int = 8 * 1024 * 1024
"""Logical RGBA8 bytes kept the same way beyond the active `KEEP_COMMITS` window."""

comptime KEEP_COMMITS: UInt64 = 16
"""Commits a bitmap stays after a view drew it or it finished, whatever the caps."""

comptime MAX_FINISHED: Int = 4096
comptime MAX_FINISHED_BYTES: Int = 1024 * 1024
comptime FINISHED_OVERHEAD: Int = 64
"""What one remembered source costs besides its text: its key in two maps and its count."""

comptime MAX_ROWS: Int = 4096
"""Rows whose waiting sources are remembered."""

comptime NONE: Int = -1
"""Sentinel slot index: no neighbor, an empty end, or the end of the free list (`u32::MAX`)."""


def _enc_src(src: String, display: Bool) -> String:
    """Unambiguous map key for `(src, display)`: a display flag, the byte length, then the text."""
    var out = String("1" if display else "0")
    out += String(src.byte_length())
    out += ":"
    out += src
    return out^


def _enc_key(
    src: String, display: Bool, em_bits: UInt32, ink0: UInt8, ink1: UInt8, ink2: UInt8, ink3: UInt8,
    scale_bits: UInt32,
) -> String:
    """Unambiguous map key for a full `MathKey`: the source encoding, then the numeric fields."""
    var out = _enc_src(src, display)
    out += "|"
    out += String(em_bits)
    out += ","
    out += String(ink0)
    out += ","
    out += String(ink1)
    out += ","
    out += String(ink2)
    out += ","
    out += String(ink3)
    out += ","
    out += String(scale_bits)
    return out^


def _enc_mkey(k: MathKey) -> String:
    return _enc_key(k.src, k.display, k.em_bits, k.ink0, k.ink1, k.ink2, k.ink3, k.scale_bits)


def _enc_bkey(k: BorrowedMathKey) -> String:
    return _enc_key(k.src, k.display, k.em_bits, k.ink0, k.ink1, k.ink2, k.ink3, k.scale_bits)


def _blank_rendered() -> RenderedMath:
    return RenderedMath(UInt64(0), Pixels(), Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0), 0)


# ---------------------------------------------------------------------------------------------
# Lru: an O(1) least-recently-used list backed by a free-list arena (`head` = oldest).
# ---------------------------------------------------------------------------------------------


@fieldwise_init
struct LruSlot[K: Copyable & Deinitable](Copyable, Movable):
    """Rust `enum LruSlot { Occupied { key, prev, next }, Free { next } }` as a flat struct."""

    var occupied: Bool
    var key: Optional[Self.K]
    var prev: Int
    var next: Int


struct Lru[K: Copyable & Deinitable](Copyable, Movable):
    """Rust `Lru<K>`: `slots` is the arena, `head` the oldest slot, `tail` the newest."""

    var slots: List[LruSlot[Self.K]]
    var free_head: Int
    var head: Int
    var tail: Int
    var count: Int

    def __init__(out self):
        self.slots = List[LruSlot[Self.K]]()
        self.free_head = NONE
        self.head = NONE
        self.tail = NONE
        self.count = 0

    def push(mut self, var key: Self.K) -> Int:
        """Appends `key` as the newest entry and returns its stable slot index."""
        var prev = self.tail
        var idx: Int
        if self.free_head != NONE:
            idx = self.free_head
            self.free_head = self.slots[idx].next
            self.slots[idx] = LruSlot[Self.K](True, Optional[Self.K](key^), prev, NONE)
        else:
            idx = len(self.slots)
            self.slots.append(LruSlot[Self.K](True, Optional[Self.K](key^), prev, NONE))
        if prev == NONE:
            self.head = idx
        else:
            self.slots[prev].next = idx
        self.tail = idx
        self.count += 1
        return idx

    def touch(mut self, idx: Int):
        """Moves the resident entry at `idx` to `tail` (most recently used) without moving its key."""
        if idx == self.tail:
            return
        if idx < 0 or idx >= len(self.slots) or not self.slots[idx].occupied:
            return
        var prev = self.slots[idx].prev
        var next = self.slots[idx].next
        self._unlink_neighbors(prev, next)
        var old_tail = self.tail
        if old_tail == NONE:
            self.head = idx
        else:
            self.slots[old_tail].next = idx
        self.slots[idx].prev = old_tail
        self.slots[idx].next = NONE
        self.tail = idx

    def remove(mut self, idx: Int) -> Optional[Self.K]:
        """Removes the resident entry at `idx`, frees its slot and returns its key."""
        if idx < 0 or idx >= len(self.slots) or not self.slots[idx].occupied:
            return None
        var key = self.slots[idx].key.value().copy()
        var prev = self.slots[idx].prev
        var next = self.slots[idx].next
        self.slots[idx] = LruSlot[Self.K](False, Optional[Self.K](), NONE, self.free_head)
        self.free_head = idx
        self.count -= 1
        self._unlink_neighbors(prev, next)
        return Optional[Self.K](key^)

    def pop_lru(mut self) -> Optional[Self.K]:
        if self.head == NONE:
            return None
        return self.remove(self.head)

    def _unlink_neighbors(mut self, prev: Int, next: Int):
        if prev == NONE:
            self.head = next
        else:
            self.slots[prev].next = next
        if next == NONE:
            self.tail = prev
        else:
            self.slots[next].prev = prev

    def keys(self) -> List[Self.K]:
        """Rust `Lru::iter`: the keys from oldest to newest."""
        var out = List[Self.K]()
        var cur = self.head
        while cur != NONE:
            out.append(self.slots[cur].key.value().copy())
            cur = self.slots[cur].next
        return out^

    def is_empty(self) -> Bool:
        return self.count == 0

    def clear(mut self):
        self.slots = List[LruSlot[Self.K]]()
        self.free_head = NONE
        self.head = NONE
        self.tail = NONE
        self.count = 0


# ---------------------------------------------------------------------------------------------
# Finished: the finish count each (source, display) pair last finished at.
# ---------------------------------------------------------------------------------------------


@fieldwise_init
struct FinishedEntry(Copyable, Movable):
    var at: UInt64
    var slot: Int


struct Finished(Copyable, Movable):
    """Rust `Finished`: bounded in entries and bytes, the oldest finish dropped first."""

    var by_src: Dict[String, FinishedEntry]
    var order: Lru[MathSrcKey]
    var count: UInt64
    var floor: UInt64
    var bytes: Int
    var max_entries: Int
    var max_bytes: Int

    def __init__(out self):
        self.by_src = Dict[String, FinishedEntry]()
        self.order = Lru[MathSrcKey]()
        self.count = 0
        self.floor = 0
        self.bytes = 0
        self.max_entries = MAX_FINISHED
        self.max_bytes = MAX_FINISHED_BYTES

    def __init__(out self, max_entries: Int, max_bytes: Int):
        self.by_src = Dict[String, FinishedEntry]()
        self.order = Lru[MathSrcKey]()
        self.count = 0
        self.floor = 0
        self.bytes = 0
        self.max_entries = max_entries
        self.max_bytes = max_bytes

    def get(self, src: String, display: Bool) -> UInt64:
        """The count `(src, display)` last finished at, or the floor when it isn't listed."""
        var ek = _enc_src(src, display)
        if ek in self.by_src:
            return self.by_src.get(ek, FinishedEntry(0, NONE)).at
        return self.floor

    def record(mut self, var key: MathSrcKey):
        """`key` finished: it gets the next count, and the oldest go past the bounds."""
        self.count += 1
        var n = self.count
        var ek = _enc_src(key.src, key.display)
        if ek in self.by_src:
            var slot = self.by_src.get(ek, FinishedEntry(0, NONE)).slot
            self.by_src[ek] = FinishedEntry(n, slot)
            self.order.touch(slot)
        else:
            self.bytes += key.src.byte_length() + FINISHED_OVERHEAD
            var slot = self.order.push(key.copy())
            self.by_src[ek] = FinishedEntry(n, slot)
        while self.order.count > 1 and (len(self.by_src) > self.max_entries or self.bytes > self.max_bytes):
            var oldest = self.order.pop_lru()
            if not oldest:
                break
            var ok = oldest.value().copy()
            var ok_enc = _enc_src(ok.src, ok.display)
            if ok_enc in self.by_src:
                var entry = self.by_src.pop(ok_enc, FinishedEntry(0, NONE))
                self.bytes = max(0, self.bytes - (ok.src.byte_length() + FINISHED_OVERHEAD))
                self.floor = max(self.floor, entry.at)

    def bump_all(mut self):
        """Advances the floor past every prior count and clears the per-source entries."""
        self.count += 1
        self.floor = self.count
        self.by_src = Dict[String, FinishedEntry]()
        self.order.clear()
        self.bytes = 0

    def advance(self, mut waiting: List[Tuple[MathSrcKey, UInt64]]) -> Bool:
        """Brings each waiting `(src, display)` key's count up to date; true when any moved."""
        var moved = False
        for i in range(len(waiting)):
            var now = self.get(waiting[i][0].src, waiting[i][0].display)
            if now != waiting[i][1]:
                waiting[i] = (waiting[i][0].copy(), now)
                moved = True
        return moved

    def len(self) -> Int:
        return len(self.by_src)


# ---------------------------------------------------------------------------------------------
# MathCache: the bounded bitmap cache.
# ---------------------------------------------------------------------------------------------


@fieldwise_init
struct CacheEntry(Copyable, Movable):
    """Rust `enum CacheEntry { Pending, Failed, Ready(RenderedMath) }`: kind 0 Pending, 1 Failed, 2 Ready."""

    var kind: Int
    var rendered: RenderedMath


@fieldwise_init
struct Cached(Copyable, Movable):
    """Rust `Cached { entry, used, slot }`, plus the key so eviction can find its source."""

    var entry: CacheEntry
    var used: UInt64
    var slot: Int
    var key: MathKey


def _blank_cached() -> Cached:
    return Cached(
        CacheEntry(0, _blank_rendered()),
        UInt64(0),
        NONE,
        MathKey("", False, UInt32(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt32(0)),
    )


struct MathCache(Movable):
    """Rust `MathCache` without the reload queue, the gauge and the `Waiting` render queue."""

    var entries: Dict[String, Cached]
    var order: Lru[MathKey]
    var rendered_srcs: Dict[String, Int]
    var total_bytes: Int
    var commit: UInt64
    var finished: Finished

    def __init__(out self):
        self.entries = Dict[String, Cached]()
        self.order = Lru[MathKey]()
        self.rendered_srcs = Dict[String, Int]()
        self.total_bytes = 0
        self.commit = 0
        self.finished = Finished()

    def hit_borrowed(mut self, lookup: BorrowedMathKey, commit: UInt64) -> Optional[MathStatus]:
        """Looks up `lookup`, updates `used`, and promotes ready entries to most recently used."""
        var ek = _enc_bkey(lookup)
        if ek not in self.entries:
            return None
        var cur = self.entries.get(ek, _blank_cached())
        cur.used = commit
        self.entries[ek] = cur.copy()
        var slot = cur.slot
        var kind = cur.entry.kind
        if kind == 2:
            self.order.touch(slot)
            return MathStatus(0, cur.entry.rendered.copy())
        if kind == 1:
            return MathStatus(2, _blank_rendered())
        return MathStatus(1, _blank_rendered())

    def is_rendered_styled(self, src: String, display: Bool) -> Bool:
        return _enc_src(src, display) in self.rendered_srcs

    def take_entry(mut self, key: MathKey) -> Optional[RenderedMath]:
        """Removes `key`; returns its bitmap when it was ready."""
        var ek = _enc_mkey(key)
        if ek not in self.entries:
            return None
        var c = self.entries.pop(ek, _blank_cached())
        _ = self.order.remove(c.slot)
        if c.entry.kind == 2:
            self.total_bytes = max(0, self.total_bytes - c.entry.rendered.byte_len)
            var se = _enc_src(key.src, key.display)
            var count = self.rendered_srcs.get(se, 0)
            if count <= 1:
                _ = self.rendered_srcs.pop(se, 0)
            else:
                self.rendered_srcs[se] = count - 1
            return Optional[RenderedMath](c.entry.rendered.copy())
        return None

    def remove_entry(mut self, key: MathKey):
        _ = self.take_entry(key)

    def evictable(self, key: MathKey) -> Bool:
        """Not still rendering, and neither drawn nor finished within the last `KEEP_COMMITS` commits."""
        var ek = _enc_mkey(key)
        if ek not in self.entries:
            return False
        return self.entries.get(ek, _blank_cached()).entry.kind != 0 and self.entries.get(ek, _blank_cached()).used + KEEP_COMMITS < self.commit

    def _oldest_evictable(self, skip: MathKey) -> Optional[MathKey]:
        var cur = self.order.head
        while cur != NONE:
            var k = self.order.slots[cur].key.value().copy()
            var nxt = self.order.slots[cur].next
            if not (k == skip) and self.evictable(k):
                return Optional[MathKey](k^)
            cur = nxt
        return None

    def insert_returning_evicted(mut self, var key: MathKey, var entry: CacheEntry) -> List[RenderedMath]:
        """Inserts `key`, then evicts the least recently used evictable entries past the caps."""
        var used = self.commit
        var evicted = List[RenderedMath]()
        var prev = self.take_entry(key)
        if prev:
            evicted.append(prev.value().copy())
        var ek = _enc_mkey(key)
        if entry.kind == 2:
            self.total_bytes += entry.rendered.byte_len
            var se = _enc_src(key.src, key.display)
            self.rendered_srcs[se] = self.rendered_srcs.get(se, 0) + 1
        var slot = self.order.push(key.copy())
        self.entries[ek] = Cached(entry^, used, slot, key.copy())
        while len(self.entries) > MAX_CACHE_ENTRIES or self.total_bytes > MAX_CACHE_BYTES:
            var oldest = self._oldest_evictable(key)
            if not oldest:
                break
            var old = self.take_entry(oldest.value())
            if old:
                evicted.append(old.value().copy())
        return evicted^

    def take_bitmaps(mut self) -> List[RenderedMath]:
        """Drops every ready bitmap; pending and failed entries stay."""
        var dropped = List[RenderedMath]()
        var keys = List[String]()
        for ek in self.entries.keys():
            if self.entries.get(ek, _blank_cached()).entry.kind == 2:
                keys.append(ek)
        for i in range(len(keys)):
            var c = self.entries.pop(keys[i], _blank_cached())
            _ = self.order.remove(c.slot)
            self.total_bytes = max(0, self.total_bytes - c.entry.rendered.byte_len)
            var se = _enc_src(c.key.src, c.key.display)
            var count = self.rendered_srcs.get(se, 0)
            if count <= 1:
                _ = self.rendered_srcs.pop(se, 0)
            else:
                self.rendered_srcs[se] = count - 1
            dropped.append(c.entry.rendered.copy())
        return dropped^

    def clear_failed(mut self) -> Bool:
        """Drops negatively cached `Failed` entries. Returns `True` if any entry was removed."""
        var keys = List[String]()
        for ek in self.entries.keys():
            if self.entries.get(ek, _blank_cached()).entry.kind == 1:
                keys.append(ek)
        for i in range(len(keys)):
            var c = self.entries.pop(keys[i], _blank_cached())
            _ = self.order.remove(c.slot)
        return len(keys) > 0

    def lru_keys(self) -> List[MathKey]:
        return self.order.keys()


# ---------------------------------------------------------------------------------------------
# Rows: the waiting sources of each row, with the least recently built or waiting row dropped first.
# ---------------------------------------------------------------------------------------------


@fieldwise_init
struct RowId(Copyable, Movable):
    var runtime_id: UInt64
    var key: String


@fieldwise_init
struct Row(Copyable, Movable):
    """Rust `Row`: the `(src, display)` keys still rendering when the row last built."""

    var waiting: List[Tuple[MathSrcKey, UInt64]]
    var waiting_bytes: Int
    var waiting_gen: Optional[UInt64]
    var overflow_gen: Optional[UInt64]
    var version: UInt64
    var slot: Int


def _blank_row() -> Row:
    return Row(List[Tuple[MathSrcKey, UInt64]](), 0, None, None, UInt64(0), NONE)


def _enc_row(runtime_id: UInt64, key: String) -> String:
    return String(runtime_id) + ":" + key


struct Rows(Movable):
    """Rust `Rows`: the rows keyed per runtime id and row key, least recently used dropped first."""

    var rows: Dict[String, Row]
    var order: Lru[RowId]
    var max: Int

    def __init__(out self):
        self.rows = Dict[String, Row]()
        self.order = Lru[RowId]()
        self.max = MAX_ROWS

    def __init__(out self, max: Int):
        self.rows = Dict[String, Row]()
        self.order = Lru[RowId]()
        self.max = max if max > 1 else 1

    def set_waiting_at(
        mut self, runtime_id: UInt64, key: String, var waiting: List[Tuple[MathSrcKey, UInt64]], start_gen: UInt64,
    ):
        """Row `(runtime_id, key)` built again, drawing `waiting` while it rendered (sampled at `start_gen`)."""
        var wb = waiting_bytes(waiting)
        var wg: Optional[UInt64] = None
        if len(waiting) > 0:
            wg = Optional[UInt64](start_gen)
        var ek = _enc_row(runtime_id, key)
        if ek in self.rows:
            var row = self.rows.get(ek, _blank_row()).copy()
            row.waiting = waiting^
            row.waiting_bytes = wb
            row.waiting_gen = wg
            row.overflow_gen = None
            self.order.touch(row.slot)
            self.rows[ek] = row^
            return
        while len(self.rows) >= self.max:
            var oldest = self.order.pop_lru()
            if not oldest:
                break
            _ = self.rows.pop(_enc_row(oldest.value().runtime_id, oldest.value().key), _blank_row())
        var slot = self.order.push(RowId(runtime_id, key))
        self.rows[ek] = Row(waiting^, wb, wg, None, UInt64(0), slot)

    def extend_waiting(
        mut self, runtime_id: UInt64, key: String, var waiting: List[Tuple[MathSrcKey, UInt64]], start_gen: UInt64,
    ):
        """Merges sorted, deduplicated `waiting` into row `(runtime_id, key)` under the per-row cap."""
        var ek = _enc_row(runtime_id, key)
        if ek not in self.rows:
            self.set_waiting_at(runtime_id, key, List[Tuple[MathSrcKey, UInt64]](), start_gen)
        var row = self.rows.get(ek, _blank_row()).copy()
        var dst = row.waiting^
        var merged = merge_waiting(dst, row.waiting_bytes, row.waiting_gen, row.overflow_gen, waiting^, start_gen)
        row.waiting = dst^
        row.waiting_bytes = merged[0]
        row.waiting_gen = merged[1]
        row.overflow_gen = merged[2]
        self.order.touch(row.slot)
        self.rows[ek] = row^

    def version_with_gen(mut self, runtime_id: UInt64, key: String, cur_gen: UInt64, finished: Finished) -> UInt64:
        """Row `(runtime_id, key)`'s version, moved when a source it waits on finished (`Finished.advance`)."""
        var ek = _enc_row(runtime_id, key)
        if ek not in self.rows:
            return 0
        var row = self.rows.get(ek, _blank_row()).copy()
        if row.overflow_gen:
            self.order.touch(row.slot)
            var since = row.overflow_gen.value()
            if since != cur_gen:
                row.overflow_gen = Optional[UInt64](cur_gen)
                row.version += 1
            self.rows[ek] = row.copy()
            return row.version
        if len(row.waiting) == 0:
            return row.version
        self.order.touch(row.slot)
        var dst = row.waiting^
        var moved = finished.advance(dst)
        row.waiting = dst^
        if moved:
            row.version += 1
        var version = row.version
        self.rows[ek] = row^
        return version

    def len(self) -> Int:
        return len(self.rows)

    def contains(self, runtime_id: UInt64, key: String) -> Bool:
        return _enc_row(runtime_id, key) in self.rows

    def waiting_len(self, runtime_id: UInt64, key: String) -> Int:
        var ek = _enc_row(runtime_id, key)
        if ek not in self.rows:
            return 0
        return len(self.rows.get(ek, _blank_row()).waiting)

    def is_overflowed(self, runtime_id: UInt64, key: String) -> Bool:
        var ek = _enc_row(runtime_id, key)
        if ek not in self.rows:
            return False
        return Bool(self.rows.get(ek, _blank_row()).overflow_gen)
