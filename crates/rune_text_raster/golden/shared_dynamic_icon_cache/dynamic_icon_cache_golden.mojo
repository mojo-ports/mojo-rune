# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/dynamic/cache.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Drives `DynamicIconCache` with the same xorshift operation stream as rust/src/main.rs and
prints the state after every step, for diff against the Rust output.

Owned icon ids are counted here (the Rust side uses the process-wide counter inside
`OwnedIcon::from_parts`), so the two streams match as long as every icon is created once,
in the same order, before it is registered.

Usage: sh crates/rune_text_raster/golden/shared_dynamic_icon_cache/run.sh
"""

from rune_text_raster.shared.dynamic_icon_cache import (
    DynamicIconCache,
    _BUCKET_ENTRY_BYTES,
    _MAP_ENTRY_BYTES,
    _SLOT_BYTES,
)
from rune_text_types.tt_dynamic_icon_id import DynamicIconId
from rune_text_types.tt_dynamic_icon_limits import DynamicIconLimits
from rune_text_types.tt_owned_icon_value import OwnedIconValue

comptime STEPS: Int = 1500


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _below(mut s: UInt64, n: UInt64) -> UInt64:
    return _next(s) % n


def _tf(value: Bool) -> String:
    return "true" if value else "false"


def _ids(ids: List[UInt64]) -> String:
    var out = String("[")
    for i in range(len(ids)):
        if i > 0:
            out += ","
        out += String(ids[i])
    return out + "]"


def _id(id: DynamicIconId) -> String:
    return String(id.slot()) + "/" + String(id.generation())


def _icon_text(icon: OwnedIconValue) -> String:
    return (
        String(icon.id()) + " " + String(icon.name()) + " " + String(Int(icon.view()))
        + " " + String(icon.body().byte_length())
    )


def _state(cache: DynamicIconCache) -> String:
    return (
        " live=" + String(cache.live_count())
        + " bytes=" + String(cache.byte_count())
        + " evictions=" + String(cache.eviction_count())
    )


def _view(k: UInt64) -> Float32:
    if k == 0:
        return 0.0
    elif k == 1:
        return 16.0
    elif k == 2:
        return 24.0
    return 48.0


def main():
    var rng: UInt64 = 0x9E3779B97F4A7C15
    var cache = DynamicIconCache(DynamicIconLimits(UInt(64), UInt(4096), UInt(4)))
    var history = List[DynamicIconId]()
    var next_owned: UInt64 = 1

    for step in range(STEPS):
        var r = _below(rng, 100)
        var line: String
        if r < 45:
            var k = _below(rng, 12)
            var rep = _below(rng, 6) + 1
            var view_k = _below(rng, 4)
            if _below(rng, 40) == 0:
                rep = 1200
            var body = String("")
            for _ in range(Int(rep)):
                body += "<p/>"
            var icon = OwnedIconValue.from_parts(next_owned, "icon-" + String(k), _view(view_k), body)
            next_owned += 1
            var res = cache.register_owned(icon^)
            var text: String
            if res.error:
                text = "err " + res.error.value().display()
            else:
                var id = res.id.value()
                history.append(id)
                text = "ok " + _id(id)
            line = "ins " + text + " ev=" + _ids(res.evicted)
        elif r < 60:
            var pick = _below(rng, UInt64(len(history) + 1))
            var id = DynamicIconId(UInt32(0), UInt64(1))
            if Int(pick) < len(history):
                id = history[Int(pick)]
            var got = cache.get(id)
            line = "get " + _id(id) + " -> " + (_icon_text(got.value()) if got else "none")
        elif r < 65:
            var pick = _below(rng, UInt64(len(history) + 1))
            var id = DynamicIconId(UInt32(0), UInt64(1))
            if Int(pick) < len(history):
                id = history[Int(pick)]
            var got = cache.peek(id)
            line = "peek " + _id(id) + " -> " + (_icon_text(got.value()) if got else "none")
        elif r < 70:
            var pick = _below(rng, UInt64(len(history) + 1))
            var id = DynamicIconId(UInt32(0), UInt64(1))
            if Int(pick) < len(history):
                id = history[Int(pick)]
            line = "contains " + _id(id) + " " + _tf(cache.contains(id))
        elif r < 78:
            var pick = _below(rng, UInt64(len(history) + 1))
            var id = DynamicIconId(UInt32(0), UInt64(1))
            if Int(pick) < len(history):
                id = history[Int(pick)]
            var got = cache.remove(id)
            line = "remove " + _id(id) + " -> " + (_icon_text(got.value()) if got else "none")
        elif r < 84:
            var entries = cache.live_entries()
            var drop = List[DynamicIconId]()
            for i in range(len(entries)):
                if entries[i][1] % 3 == 0:
                    drop.append(entries[i][0])
            var ev = cache.remove_ids(drop)
            line = "retain ev=" + _ids(ev)
        elif r < 90:
            var me = _below(rng, 12)
            var max_entries = UInt(0) if me == 11 else UInt(me + 1)
            var max_bytes = UInt(1500 + _below(rng, 3000))
            var shrink = UInt(_below(rng, 8))
            var ev = cache.set_limits(DynamicIconLimits(max_entries, max_bytes, shrink))
            line = "limits " + String(max_entries) + " " + String(max_bytes) + " " + String(shrink) + " ev=" + _ids(ev)
        elif r < 92:
            var ev = cache.clear()
            line = "clear ev=" + _ids(ev)
        else:
            cache.trim()
            line = "trim"
        print(String(step) + " " + line + _state(cache))

    print("sizes slot=" + String(_SLOT_BYTES) + " map=" + String(_MAP_ENTRY_BYTES) + " bucket=" + String(_BUCKET_ENTRY_BYTES))
    print("final" + _state(cache) + " empty=" + _tf(cache.is_empty()))
