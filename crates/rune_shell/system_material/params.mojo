# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/system_material/params.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded FIFO fade-mask cache of system_material/params.rs (partial port, step 121.26).

Ported: `BoundedMaskCache` (entry-count and byte-cap FIFO eviction) and the `FadeMaskKey` it keys on.
Not ported: `build_fade_mask_pixels`, `BackdropConfig`, `MaterialParams` and the rest of params.rs,
and the `system_material/mod.rs` items (`PresentFlag`, `STATIC_SETTLE_FRAMES`,
`material_sync_flag`), which are blocked on 120.3 and 120.6.

Stand-ins (the upstream sources are in the rune-el crate, which has no Mojo system_material
port yet): `FadeMaskKey` is a local struct with the same four fields and equality. The
`MAX_MASK_CACHE_ENTRIES` and `MAX_MASK_CACHE_BYTES` constants are copied from
rune-el system_material/params.rs (8 and 256 KiB). Replace both with the rune-el items when
that port lands.

Deviations: Rust `get_or_insert_with` takes a `FnOnce` build closure, which Mojo 1.3 cannot
store. The port splits it into `lookup` (hit: index of the entry, miss: -1) and `insert`, which
the caller runs only on a miss and only when the build succeeded. A failed build is simply not
inserted, so accounting is unchanged. `lookup` returns an index instead of `Option<&V>`.
"""

from std.collections import List

comptime MAX_MASK_CACHE_ENTRIES = 8
comptime MAX_MASK_CACHE_BYTES = 256 * 1024


struct FadeMaskKey(Copyable, Movable):
    var left: Int
    var right: Int
    var top: Int
    var bottom: Int

    def __init__(out self, left: Int, right: Int, top: Int, bottom: Int):
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom

    def __eq__(self, other: FadeMaskKey) -> Bool:
        return (
            self.left == other.left
            and self.right == other.right
            and self.top == other.top
            and self.bottom == other.bottom
        )


struct BoundedMaskCache[V: Copyable & Deinitable](Movable):
    var keys: List[FadeMaskKey]
    var sizes: List[Int]
    var values: List[Self.V]
    var total_bytes: Int

    def __init__(out self):
        self.keys = List[FadeMaskKey]()
        self.sizes = List[Int]()
        self.values = List[Self.V]()
        self.total_bytes = 0

    def len(self) -> Int:
        return len(self.keys)

    def lookup(self, key: FadeMaskKey) -> Int:
        """Index of the entry for `key`, or -1. A hit does not change FIFO order."""
        for i in range(len(self.keys)):
            if self.keys[i] == key:
                return i
        return -1

    def contains(self, key: FadeMaskKey) -> Bool:
        return self.lookup(key) >= 0

    def insert(mut self, key: FadeMaskKey, bytes: Int, var value: Self.V):
        """Append an entry after evicting the oldest ones until both caps fit."""
        while len(self.keys) >= MAX_MASK_CACHE_ENTRIES or (
            self.total_bytes + bytes > MAX_MASK_CACHE_BYTES and len(self.keys) > 0
        ):
            if len(self.keys) == 0:
                break
            _ = self.keys.pop(0)
            var evicted = self.sizes.pop(0)
            _ = self.values.pop(0)
            self.total_bytes -= evicted
        self.keys.append(key.copy())
        self.sizes.append(bytes)
        self.values.append(value^)
        self.total_bytes += bytes
