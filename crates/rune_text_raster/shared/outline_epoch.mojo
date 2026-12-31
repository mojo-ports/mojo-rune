# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/fill/outline_epoch.rs (GPU key helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""GPU key bookkeeping from outline_epoch.rs: the per-page `gpu_keys` lists and their
`gpu_key_index` (key -> position in its page list).

Ported here: `push_fill`, `drain_page_gpu_keys`, `swap_remove_gpu_key_at`, `remove_gpu_key_inner`.

Not ported (needs later parts): `forget_on_shelf` (needs `Shelf` page access and `AtlasPage`),
the `OutlineEpochState` step machine, and the `Atlas` methods that call these helpers.

Deviations:
- `Vec<Vec<GlyphKey>>` is `List[List[GlyphKey]]`. `GlyphMap<u32>` is `Dict[GlyphKey, UInt32]`.
- `Entry::Occupied` checks become `Dict.get` followed by `Dict.pop`.
"""
from rune_text_raster.shared.glyph_key import GlyphKey, GlyphMap


def push_fill(mut fills: List[List[GlyphKey]], page: Int, key: GlyphKey):
    while len(fills) <= page:
        fills.append(List[GlyphKey]())
    fills[page].append(key)


def drain_page_gpu_keys(mut keys: List[GlyphKey], mut gpu_key_index: GlyphMap[UInt32]):
    for key in keys:
        _ = gpu_key_index.pop(key, UInt32(0))
    keys.clear()


def swap_remove_gpu_key_at(
    mut keys: List[GlyphKey], mut gpu_key_index: GlyphMap[UInt32], idx: Int
):
    var removed = keys[idx]
    var last = len(keys) - 1
    if idx != last:
        keys[idx] = keys[last]
    _ = keys.pop()
    var cur = gpu_key_index.get(removed)
    if cur and cur.value() == UInt32(idx):
        _ = gpu_key_index.pop(removed, UInt32(0))
    if idx < len(keys):
        gpu_key_index[keys[idx]] = UInt32(idx)


def remove_gpu_key_inner(
    mut gpu_keys: List[List[GlyphKey]],
    mut gpu_key_index: GlyphMap[UInt32],
    page: Int,
    key: GlyphKey,
):
    var found = gpu_key_index.get(key)
    if not found:
        return
    var idx = Int(found.value())
    _ = gpu_key_index.pop(key, UInt32(0))
    if page >= len(gpu_keys):
        return
    if idx >= len(gpu_keys[page]) or gpu_keys[page][idx] != key:
        return
    var last = len(gpu_keys[page]) - 1
    if idx != last:
        gpu_keys[page][idx] = gpu_keys[page][last]
    _ = gpu_keys[page].pop()
    if idx < len(gpu_keys[page]):
        gpu_key_index[gpu_keys[page][idx]] = UInt32(idx)
