# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/zst_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Partial port (step 86.12): the type-independent cache core only.
#
# Upstream keeps one thread-local cache of stateless handler `Rc`s keyed by `TypeId` of
# `(Tag, S, F, V)`. The core is a 4-slot MRU list probed by key equality, an overflow dictionary,
# and a per-handler-slot cap of MAX_CACHE_LEN entries. This file ports that core generically:
# keys are caller-supplied `Int`s (standing in for `TypeId`), values are any `Copyable & Movable`
# type, and each entry records the handler slot it counts against.
#
# Lives at el/handlers/zst_cache.mojo to match upstream's el/handlers/zst_cache.rs.
#
# Decision in force: the `cached_*` constructors pass through. They return the handler they are
# given and store nothing (no closures are kept), so the cache is never filled by them. Upstream's
# identity checks (`Rc::ptr_eq`, shared `Rc` per key) are not made by the constructors. The cache
# core also has `get_or_insert`, the sharing rule of upstream `cached_*` (same key gives the same
# value; a full slot falls back to an unstored value), with identity compared on values (explicit
# ids in the tests) instead of `Rc::ptr_eq`. It is not yet wired into the handler constructors.
#
# Not ported yet (blocked): the thread-local cache itself, the `CachedHandler` wrappers, and the
# upstream tests that build elements through the constructors (they need `el/mod.mojo` handler
# aliases, `Tx`-taking handlers and the rune_core rest-hook surface).
"""Bounded MRU + overflow cache for stateless handler values (generic core of `zst_cache`)."""

from std.collections import Dict

comptime MRU_LEN = 4
comptime MAX_CACHE_LEN = 256


def cached_handler[H: Movable](var handler: H) -> H:
    """Pass-through `cached_*` constructor: returns `handler` unchanged and caches nothing."""
    return handler^


struct CacheEntry[V: Copyable & Deinitable](Copyable, Movable):
    var key: Int
    var slot: Int
    var value: Self.V

    def __init__(out self, key: Int, slot: Int, var value: Self.V):
        self.key = key
        self.slot = slot
        self.value = value^


struct ZstCache[V: Copyable & Deinitable](Copyable, Movable):
    """Two-tier cache: up to MRU_LEN recent entries in `mru` (front is most recent), the rest in
    `overflow`. `counts[slot]` tracks live entries per slot and never exceeds MAX_CACHE_LEN."""

    var mru: List[CacheEntry[Self.V]]
    var overflow: Dict[Int, CacheEntry[Self.V]]
    var counts: List[Int]

    def __init__(out self, slot_count: Int):
        self.mru = List[CacheEntry[Self.V]]()
        self.overflow = Dict[Int, CacheEntry[Self.V]]()
        self.counts = List[Int]()
        for _ in range(slot_count):
            self.counts.append(0)

    def get(mut self, key: Int) raises -> Optional[Self.V]:
        """Returns a copy of the cached value for `key`, promoting it to the MRU front."""
        for i in range(len(self.mru)):
            if self.mru[i].key == key:
                var entry = self.mru.pop(i)
                var hit = entry.value.copy()
                self.mru.insert(0, entry^)
                return hit^
        if key not in self.overflow:
            return None
        var entry = self.overflow.pop(key)
        var hit = entry.value.copy()
        self._push_front(entry^)
        return hit^

    def insert(mut self, key: Int, slot: Int, var value: Self.V) -> Bool:
        """Stores `value` under `key` unless the key is present or `slot` is at MAX_CACHE_LEN.
        Returns True when stored; False means the caller keeps ownership of its fresh value."""
        if self.contains(key):
            return False
        if self.counts[slot] >= MAX_CACHE_LEN:
            return False
        self._push_front(CacheEntry[Self.V](key, slot, value^))
        self.counts[slot] += 1
        return True

    def get_or_insert(mut self, key: Int, slot: Int, var fresh: Self.V) raises -> Self.V:
        """Cache-core form of upstream `cached_*` sharing. Upstream returns the same `Rc` for the
        same `TypeId` key (`Rc::ptr_eq`); here the value itself plays the role of the `Rc`, so
        callers compare the returned values (for example explicit ids) with `==`.

        Returns the stored value when `key` is present. Otherwise stores `fresh` under `key` if
        `slot` has room and returns it. When the slot is at MAX_CACHE_LEN, `fresh` is returned
        unstored, so the next call with the same key gets a new value (upstream fallback)."""
        for i in range(len(self.mru)):
            if self.mru[i].key == key:
                return self.mru[i].value.copy()
        if key in self.overflow:
            return self.overflow[key].value.copy()
        if self.counts[slot] >= MAX_CACHE_LEN:
            return fresh^
        var out = fresh.copy()
        self._push_front(CacheEntry[Self.V](key, slot, fresh^))
        self.counts[slot] += 1
        return out^

    def contains(self, key: Int) -> Bool:
        for i in range(len(self.mru)):
            if self.mru[i].key == key:
                return True
        return key in self.overflow

    def count(self, slot: Int) -> Int:
        return self.counts[slot]

    def clear(mut self):
        """Drops every entry and resets per-slot counts (upstream `clear_caches`)."""
        self.mru = List[CacheEntry[Self.V]]()
        self.overflow = Dict[Int, CacheEntry[Self.V]]()
        for i in range(len(self.counts)):
            self.counts[i] = 0

    def _push_front(mut self, var entry: CacheEntry[Self.V]):
        self.mru.insert(0, entry^)
        if len(self.mru) > MRU_LEN:
            var evicted = self.mru.pop()
            self.overflow[evicted.key] = evicted^
