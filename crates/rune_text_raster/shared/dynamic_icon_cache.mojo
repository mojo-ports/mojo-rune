# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/dynamic/cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strictly bounded, generation-fenced LRU cache for runtime owned icons, with content
deduplication and explicit byte and entry budgets.

Deviations from upstream (behaviour-preserving for the observable state):
- `NEXT_CACHE_GEN` (a process-wide atomic) is the `next_gen` field of the cache, the same
  owning-counter rule as `PageGenCounter` in shared/shelf.mojo. It starts at 1 and never returns
  0. Upstream ids from two caches in one process never alias; here each cache counts on its own,
  so ids must not be mixed across caches.
- The owned icon id is allocated by `OwnedIconValue.from_parts` upstream (a process-wide
  counter). Here the caller passes the id to `OwnedIconValue`, and the cache only reads it.
- `procwatch::Gauge` and `procwatch::Lease` become `CacheLease` (atlas/cache_gauge.mojo). The
  accounted value counts lengths, not Vec capacities (capacity is not observable in Mojo).
- `SlotState` is a Copyable union that holds the LRU links and generation. The icons sit in
  `icons`, a list parallel to `slots`, because `OwnedIconValue` is Movable only and cannot be a
  union payload. Vacant slots hold a placeholder icon.
- Upstream `on_evict` callbacks (`register_owned_with_evict`, `retain_with_evict`,
  `set_limits_with_evict`, `clear_with_evict`) become returned `List[UInt64]` values: the owned
  icon ids in the order upstream calls the callback. `retain` becomes a two-step API:
  `live_entries()` lists the entries, and `remove_ids(drop)` removes the chosen ones.
- `peek` returns a clone of the icon, not a reference. Like upstream, it does not change LRU order.
- `register_svg`, `register_svg_with_limits` and `register_parts` are not ported. The plan's
  design for this task covers `register_owned` only. `rune_core` has `sanitize_svg`, so the SVG
  entry points can be added later. The golden does not cover them, so they are not checked here.
  `DynamicIconError.InvalidSvg` is therefore never produced by this file.
- Layout rule: `slot_capacity`, `gauge_bytes` and the capacity side of `trim` (`shrink_to`
  hysteresis) are not ported. `trim` still truncates trailing vacant slots and rebuilds the free
  list, as upstream does.
- `DYNAMIC_ICONS_GAUGE` (procwatch) is not ported.
- `u32::try_from` overflow on slot indices is not checked: `Int` slots cannot overflow at the
  sizes this cache is used with.
"""

from rune_text_raster.atlas.cache_gauge import CacheLease
from rune_text_types.tt_dynamic_icon_error import DynamicIconError
from rune_text_types.tt_dynamic_icon_id import DynamicIconId
from rune_text_types.tt_dynamic_icon_limits import DynamicIconLimits
from rune_text_types.tt_owned_icon_value import OwnedIconValue

comptime _NONE: Int = -1

# Rust size_of estimates for the gauge (SlotState 40, (u64, Vec<u32>) 32, u32 4). The golden
# prints them, and its Rust side checks them against a mirror of the private upstream types.
comptime _SLOT_BYTES: Int = 40
comptime _MAP_ENTRY_BYTES: Int = 32
comptime _BUCKET_ENTRY_BYTES: Int = 4


@fieldwise_init
struct _Meta(Copyable, ImplicitlyCopyable):
    """Occupied-slot fields: generation, accounted bytes and LRU links (`_NONE` for none)."""

    var generation: UInt64
    var bytes: Int
    var prev: Int
    var next: Int


union SlotState(Copyable, ImplicitlyCopyable):
    """Explicit per-slot residency state. `Vacant` holds the next free slot, `Occupied` the meta."""

    case Vacant(Int)
    case Occupied(_Meta)


@fieldwise_init
struct RegisterResult(Movable):
    """Result of `register_owned`: the id on success, or the error, plus the evicted owned ids."""

    var id: Optional[DynamicIconId]
    var error: Optional[DynamicIconError]
    var evicted: List[UInt64]


comptime LiveEntry = Tuple[DynamicIconId, UInt64]


def _clone(icon: OwnedIconValue) -> OwnedIconValue:
    return OwnedIconValue(icon.id(), String(icon.name()), icon.view(), String(icon.body()))


def _placeholder() -> OwnedIconValue:
    return OwnedIconValue.from_parts(0, "", 0.0, "")


struct DynamicIconCache(Movable):
    """Strictly bounded, generation-fenced, content-deduplicated LRU cache for runtime icons."""

    var limits: DynamicIconLimits
    var slots: List[SlotState]
    var icons: List[OwnedIconValue]
    var free_head: Int
    var lru_head: Int
    var lru_tail: Int
    var by_content: Dict[UInt64, List[Int]]
    var live: Int
    var bytes: Int
    var evictions: UInt64
    var next_gen: UInt64
    var lease: CacheLease

    def __init__(out self, limits: DynamicIconLimits):
        self.limits = limits
        self.slots = List[SlotState]()
        self.icons = List[OwnedIconValue]()
        self.free_head = _NONE
        self.lru_head = _NONE
        self.lru_tail = _NONE
        self.by_content = Dict[UInt64, List[Int]]()
        self.live = 0
        self.bytes = 0
        self.evictions = 0
        self.next_gen = 1
        self.lease = CacheLease()

    def current_limits(self) -> DynamicIconLimits:
        return self.limits

    def live_count(self) -> Int:
        return self.live

    def is_empty(self) -> Bool:
        return self.live == 0

    def byte_count(self) -> Int:
        return self.bytes

    def eviction_count(self) -> UInt64:
        return self.evictions

    def register_owned(mut self, var icon: OwnedIconValue) -> RegisterResult:
        """Inserts (or deduplicates) `icon`, evicting LRU entries to fit both budgets."""
        var evicted = List[UInt64]()
        var max_entries = Int(self.limits.max_entries)
        var max_bytes = Int(self.limits.max_bytes)
        if max_entries == 0:
            return RegisterResult(None, Optional(DynamicIconError.ZeroCapacity()), evicted^)
        var nbytes = Int(icon.approx_bytes())
        if nbytes > max_bytes:
            var err = DynamicIconError.ExceedsByteBudget(UInt(nbytes), UInt(max_bytes))
            return RegisterResult(None, Optional(err^), evicted^)
        var hash = icon.content_hash()
        var hit = self._find_same(icon, hash)
        if hit != _NONE:
            var gen = self._meta(hit).value().generation
            self._lru_touch(hit)
            return RegisterResult(Optional(DynamicIconId(UInt32(hit), gen)), None, evicted^)
        while self.live >= max_entries or self.bytes + nbytes > max_bytes:
            var victim = self.lru_tail
            if victim == _NONE:
                break
            evicted.append(self._evict(victim))
            self.evictions += 1
        var gen = self._alloc_gen()
        var meta = _Meta(gen, nbytes, _NONE, _NONE)
        var idx: Int
        if self.free_head != _NONE:
            idx = self.free_head
            self.free_head = self._vacant_next(idx)
            self.slots[idx] = SlotState.Occupied(meta)
            self.icons[idx] = icon^
        else:
            idx = len(self.slots)
            self.slots.append(SlotState.Occupied(meta))
            self.icons.append(icon^)
        self._lru_push_front(idx)
        self._bucket_add(hash, idx)
        self.live += 1
        self.bytes += nbytes
        self._sync_gauge()
        return RegisterResult(Optional(DynamicIconId(UInt32(idx), gen)), None, evicted^)

    def get(mut self, id: DynamicIconId) -> Optional[OwnedIconValue]:
        """Returns a clone of the icon and promotes it to most-recently-used."""
        var idx = self._lookup(id)
        if idx == _NONE:
            return None
        var out = _clone(self.icons[idx])
        self._lru_touch(idx)
        return Optional(out^)

    def peek(self, id: DynamicIconId) -> Optional[OwnedIconValue]:
        """Returns a clone of the icon without changing LRU order."""
        var idx = self._lookup(id)
        if idx == _NONE:
            return None
        return Optional(_clone(self.icons[idx]))

    def contains(self, id: DynamicIconId) -> Bool:
        return self._lookup(id) != _NONE

    def remove(mut self, id: DynamicIconId) -> Optional[OwnedIconValue]:
        """Removes `id` when its generation matches and returns the icon."""
        var idx = self._lookup(id)
        if idx == _NONE:
            return None
        var out = self._remove_slot(idx)
        self._sync_gauge()
        return Optional(out^)

    def live_entries(self) -> List[LiveEntry]:
        """Step one of `retain`: every live entry as (id, owned icon id), in slot order."""
        var out = List[LiveEntry]()
        for idx in range(len(self.slots)):
            if self._occupied(idx):
                var gen = self._meta(idx).value().generation
                out.append((DynamicIconId(UInt32(idx), gen), self.icons[idx].id()))
        return out^

    def remove_ids(mut self, drop: List[DynamicIconId]) -> List[UInt64]:
        """Step two of `retain`: removes each live id in `drop`, returning the owned icon ids of
        the removed entries in the order given. Stale ids are skipped."""
        var evicted = List[UInt64]()
        var removed_any = False
        for i in range(len(drop)):
            var idx = self._lookup(drop[i])
            if idx == _NONE:
                continue
            evicted.append(self._evict(idx))
            removed_any = True
        if removed_any:
            self._sync_gauge()
        return evicted^

    def set_limits(mut self, limits: DynamicIconLimits) -> List[UInt64]:
        """Applies new limits, evicting LRU entries until both budgets fit, then trims."""
        self.limits = limits
        var evicted = List[UInt64]()
        var max_entries = Int(self.limits.max_entries)
        var max_bytes = Int(self.limits.max_bytes)
        while self.live > max_entries or self.bytes > max_bytes:
            var victim = self.lru_tail
            if victim == _NONE:
                break
            evicted.append(self._evict(victim))
            self.evictions += 1
        self.trim()
        return evicted^

    def clear(mut self) -> List[UInt64]:
        """Removes every entry. The generation counter keeps advancing, so old ids stay invalid."""
        var evicted = List[UInt64]()
        for idx in range(len(self.slots)):
            if self._occupied(idx):
                evicted.append(self.icons[idx].id())
        self.slots = List[SlotState]()
        self.icons = List[OwnedIconValue]()
        self.free_head = _NONE
        self.lru_head = _NONE
        self.lru_tail = _NONE
        self.by_content = Dict[UInt64, List[Int]]()
        self.live = 0
        self.bytes = 0
        self.trim()
        return evicted^

    def trim(mut self):
        """Truncates trailing vacant slots and rebuilds the free list. The capacity side of
        upstream `shrink_to` is not ported (layout rule)."""
        var before = len(self.slots)
        while len(self.slots) > 0 and not self._occupied(len(self.slots) - 1):
            _ = self.slots.pop()
            _ = self.icons.pop()
        if len(self.slots) != before:
            var head = _NONE
            for idx in range(len(self.slots) - 1, -1, -1):
                if not self._occupied(idx):
                    self.slots[idx] = SlotState.Vacant(head)
                    head = idx
            self.free_head = head
        self._sync_gauge()

    def _occupied(self, idx: Int) -> Bool:
        if idx < 0 or idx >= len(self.slots):
            return False
        match self.slots[idx]:
            case SlotState.Occupied(_):
                return True
            case SlotState.Vacant(_):
                return False

    def _meta(self, idx: Int) -> Optional[_Meta]:
        if idx < 0 or idx >= len(self.slots):
            return None
        match self.slots[idx]:
            case SlotState.Occupied(m):
                return Optional(m)
            case SlotState.Vacant(_):
                return None

    def _vacant_next(self, idx: Int) -> Int:
        match self.slots[idx]:
            case SlotState.Vacant(next_free):
                return next_free
            case SlotState.Occupied(_):
                return _NONE

    def _put_meta(mut self, idx: Int, meta: _Meta):
        self.slots[idx] = SlotState.Occupied(meta)

    def _set_prev(mut self, idx: Int, prev: Int):
        var m = self._meta(idx)
        if m:
            var meta = m.value()
            meta.prev = prev
            self._put_meta(idx, meta)

    def _set_next(mut self, idx: Int, next: Int):
        var m = self._meta(idx)
        if m:
            var meta = m.value()
            meta.next = next
            self._put_meta(idx, meta)

    def _lookup(self, id: DynamicIconId) -> Int:
        """The live slot for `id`, or `_NONE` when the slot is vacant or the generation differs."""
        var idx = Int(id.slot())
        var m = self._meta(idx)
        if not m:
            return _NONE
        if m.value().generation != id.generation():
            return _NONE
        return idx

    def _alloc_gen(mut self) -> UInt64:
        while True:
            var g = self.next_gen
            self.next_gen += 1
            if g != 0:
                return g

    def _find_same(self, icon: OwnedIconValue, hash: UInt64) -> Int:
        var found = self.by_content.get(hash)
        if not found:
            return _NONE
        var bucket = found.value().copy()
        for i in range(len(bucket)):
            var s = bucket[i]
            if self._occupied(s) and self.icons[s].same_content(icon):
                return s
        return _NONE

    def _bucket_add(mut self, hash: UInt64, idx: Int):
        var found = self.by_content.get(hash)
        var bucket: List[Int]
        if found:
            bucket = found.value().copy()
        else:
            bucket = List[Int]()
        bucket.append(idx)
        self.by_content[hash] = bucket^

    def _bucket_remove(mut self, hash: UInt64, idx: Int):
        var found = self.by_content.get(hash)
        if not found:
            return
        var bucket = found.value().copy()
        for pos in range(len(bucket)):
            if bucket[pos] == idx:
                # swap_remove
                bucket[pos] = bucket[len(bucket) - 1]
                _ = bucket.pop()
                break
        if len(bucket) == 0:
            _ = self.by_content.pop(hash, List[Int]())
        else:
            self.by_content[hash] = bucket^

    def _lru_unlink(mut self, idx: Int):
        var m = self._meta(idx)
        if not m:
            return
        var meta = m.value()
        var prev = meta.prev
        var next = meta.next
        meta.prev = _NONE
        meta.next = _NONE
        self._put_meta(idx, meta)
        if prev != _NONE:
            self._set_next(prev, next)
        else:
            self.lru_head = next
        if next != _NONE:
            self._set_prev(next, prev)
        else:
            self.lru_tail = prev

    def _lru_push_front(mut self, idx: Int):
        var old_head = self.lru_head
        var m = self._meta(idx)
        if m:
            var meta = m.value()
            meta.prev = _NONE
            meta.next = old_head
            self._put_meta(idx, meta)
        if old_head != _NONE:
            self._set_prev(old_head, idx)
        else:
            self.lru_tail = idx
        self.lru_head = idx

    def _lru_touch(mut self, idx: Int):
        if self.lru_head == idx:
            return
        self._lru_unlink(idx)
        self._lru_push_front(idx)

    def _remove_slot(mut self, idx: Int) -> OwnedIconValue:
        """Frees an occupied slot and returns its icon. The caller checks that `idx` is occupied."""
        self._lru_unlink(idx)
        var meta = self._meta(idx).value()
        var hash = self.icons[idx].content_hash()
        self.slots[idx] = SlotState.Vacant(self.free_head)
        self.free_head = idx
        self._bucket_remove(hash, idx)
        self.live -= 1
        self.bytes -= meta.bytes
        var out = _placeholder()
        swap(out, self.icons[idx])
        return out^

    def _evict(mut self, idx: Int) -> UInt64:
        """Removes an occupied slot and returns its owned icon id."""
        var icon = self._remove_slot(idx)
        return icon.id()

    def _sync_gauge(mut self):
        var buckets = 0
        for bucket in self.by_content.values():
            buckets += len(bucket) * _BUCKET_ENTRY_BYTES
        self.lease.set(
            self.bytes
            + len(self.slots) * _SLOT_BYTES
            + buckets
            + len(self.by_content) * _MAP_ENTRY_BYTES
        )
