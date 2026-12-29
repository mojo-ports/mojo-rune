# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/ (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints IconKey Fx hashes and equality, GlyphQuad atlas_page and atlas_uv bit patterns, and
AnimState equality for 1500 xorshift64 cases. Diffed against rust/main.rs by run.sh.

Usage: sh crates/rune_text_raster/golden/shared_anim_types/run.sh"""
from std.memory import bitcast

from rune_text_raster.shared.anim_types import AnimState
from rune_text_raster.shared.atlas_quad import GlyphQuad, IconKey
from rune_text_types.tt_icon_data import IconCacheKey


def draw(mut st: UInt64) -> UInt64:
    st = st ^ (st << 13)
    st = st ^ (st >> 7)
    st = st ^ (st << 17)
    return st


def main():
    var st: UInt64 = 88172645463325252
    for i in range(1500):
        var kind = draw(st) & 1
        var addr = draw(st)
        var size = UInt32(draw(st) & 0xFFFFFFFF)
        var stroke = UInt16(draw(st) & 0xFFFF)
        var icon: IconCacheKey
        if kind == 0:
            icon = IconCacheKey.Static(UInt(addr))
        else:
            icon = IconCacheKey.Dynamic(addr)
        var key = IconKey(icon, size, stroke)
        print("key", i, key.fx_hash())
        var key2 = IconKey(icon, size, stroke ^ UInt16(draw(st) & 1))
        print("keyeq", i, Int(key == key2))

        var d1 = draw(st)
        var d2 = draw(st)
        var d3 = draw(st)
        var uv0 = Float32(d1 % 40960) / 8.0 - 1000.0
        var uv1 = Float32((d2 % 7) * 2048) + Float32(d3 % 40960) / 8.0 - 1000.0
        var q = GlyphQuad(
            SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0),
            SIMD[DType.float32, 2](uv0, uv1),
            0, 0, 0, None, False,
        )
        var uv = q.atlas_uv()
        print(
            "quad", i, q.atlas_page(),
            bitcast[DType.uint32](uv[0]), bitcast[DType.uint32](uv[1]),
        )

        var k1 = draw(st) % 3
        var p1 = Float64(draw(st) % 1000) / 7.0
        var a: AnimState
        if k1 == 0:
            a = AnimState.Moving()
        elif k1 == 1:
            a = AnimState.WaitingUntil(p1)
        else:
            a = AnimState.Finished()
        var same = draw(st) & 1 == 0
        var k2 = draw(st) % 3
        var p2 = p1
        if not same:
            p2 = Float64(draw(st) % 1000) / 7.0
        var b: AnimState
        if k2 == 0:
            b = AnimState.Moving()
        elif k2 == 1:
            b = AnimState.WaitingUntil(p2)
        else:
            b = AnimState.Finished()
        print("anim", i, Int(a == b))
