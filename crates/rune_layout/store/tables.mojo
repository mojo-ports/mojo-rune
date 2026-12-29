# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/tables.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Side-table helpers for `LayoutStore`: grid-info byte accounting, key-map sizing and slot remapping.

Ported: `detailed_grid_info_bytes`, `key_map_usable_cap` and `remap_key_map` (for a `Dict[UInt64, V]` keyed by
slot id). Not ported: the FxHash hasher (`FxU64`), `key_map_bytes`, `hash_set_bytes`, `PtrSet` and
`shrink_key_map`. Mojo's `Dict` has no custom hasher and no capacity query, so the bucket-byte estimates and
the shrink-to-capacity step have nothing to read from.
"""
from std.sys import size_of
from rune_layout.geom import Line
from rune_layout.types import DetailedGridInfo, DetailedGridTracksInfo, DetailedGridItemsInfo

comptime UNMOUNTED: UInt32 = 0xFFFFFFFF  # upstream `u32::MAX`; same value as `NO_SLOT` in store/mod.mojo


def _tracks_bytes(t: DetailedGridTracksInfo) -> Int:
    return t.positions.capacity() * size_of[Line[Float32]]() + t.collapsed_tracks.capacity() * size_of[Tuple[Int, Int]]()


def detailed_grid_info_bytes(info: DetailedGridInfo) -> Int:
    """Heap plus inline bytes of one grid-info entry (`tables.rs` line 55)."""
    return (
        size_of[DetailedGridInfo]()
        + _tracks_bytes(info.rows)
        + _tracks_bytes(info.columns)
        + info.items.capacity() * size_of[DetailedGridItemsInfo]()
    )


def key_map_usable_cap(cap: Int) -> Int:
    """Entries a key map of capacity `cap` can hold before it must grow (`tables.rs` line 100)."""
    if cap == 0:
        return 0
    if cap <= 3:
        return 3
    if cap <= 7:
        return 7
    if cap > Int.max // 8:
        return Int.max
    var scaled = cap * 8 // 7
    var buckets = 1
    while buckets < scaled:
        buckets *= 2
    return (buckets // 8) * 7


def remap_key_map[V: Copyable & Deinitable](mut map: Dict[UInt64, V], remap_table: List[UInt32]):
    """Rekeys `map` from old slot ids to new ones through `remap_table`, dropping entries that map to `UNMOUNTED`.

    Entries whose old key is outside `remap_table` are dropped too, as `tables.rs` does with `get`."""
    var next = Dict[UInt64, V]()
    for item in map.items():
        var old = item.key
        if old >= UInt64(len(remap_table)):
            continue
        var new_s = remap_table[Int(old)]
        if new_s != UNMOUNTED:
            next[UInt64(new_s)] = item.value.copy()
    map = next^
