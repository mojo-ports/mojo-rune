# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/anim/slot.rs and atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rust-comparable output for the new 52.4 slot key and atlas page records."""
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_text_raster.shared.atlas_page import AtlasPage
from rune_text_raster.shared.anim_slots import slot_key
from rune_text_types.tt_icon import Facing
from rune_text_types.tt_icon_data import IconCacheKey


def draw(mut state: UInt64) -> UInt64:
    state = state ^ (state << 13)
    state = state ^ (state >> 7)
    state = state ^ (state << 17)
    return state


def main():
    var state: UInt64 = 88172645463325252
    for i in range(2000):
        var a = draw(state)
        var px = UInt32(a % 4096)
        var size = Float32(draw(state) % 50000) / 10.0 - 100.0
        var icon_key: IconCacheKey
        if i & 1 == 0:
            icon_key = IconCacheKey.Static(UInt(draw(state) % 4096))
        else:
            icon_key = IconCacheKey.Dynamic(draw(state))
        var facing = Facing.Upright
        if i & 2 != 0:
            facing = Facing.Mirrored
        var stroke_scale = UInt16(draw(state) & 0xFFFF)
        var rate = AnimRate.from_fps(Float32(draw(state) % 6000) / 100.0 + 1.0)
        var auto = i % 3 != 0
        var indefinite = i % 5 != 0
        var scope_id = draw(state)
        var playback = AnimPlayback.AUTO()
        if not auto:
            playback = AnimPlayback.play()
        var key = slot_key(icon_key, px, size, facing, stroke_scale, rate, indefinite, playback, scope_id)
        var kind = 0
        var payload: UInt64
        match key.icon_key:
            case IconCacheKey.Static(value):
                payload = UInt64(value)
            case IconCacheKey.Dynamic(value):
                kind = 1
                payload = value
        print("slot", i, kind, payload, key.px_packed, key.stroke_scale, key.rate_bits, key.scope)
        var page = AtlasPage(a, state)
        var dirty = 0
        var dirty_rect = 0
        if page.dirty:
            dirty = 1
        if page.dirty_rect:
            dirty_rect = 1
        print(
            "page", i, page.shelf.age, page.epoch, len(page.data), dirty,
            dirty_rect, page.content_rev, page.drained_rev,
        )
