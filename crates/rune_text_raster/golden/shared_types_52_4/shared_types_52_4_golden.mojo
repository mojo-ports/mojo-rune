# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/windfoil.rs (FaceKind)
#   and crates/rune-text-raster/src/raster/windfoil/cold.rs (GpuMaskScratch)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for FaceKind and GpuMaskScratch. Prints the same lines as rust/main.rs, for a
diff of the two outputs. Run golden/shared_types_52_4/run.sh.

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
    crates/rune_text_raster/golden/shared_types_52_4/shared_types_52_4_golden.mojo"""
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_raster.shared.gpu_mask_scratch import (
    FaceKey, GpuMaskScratch, HintKey, HintMetrics,
)


def draw(mut st: UInt64) -> UInt64:
    st = st ^ (st << 13)
    st = st ^ (st >> 7)
    st = st ^ (st << 17)
    return st


def kind_name(k: FaceKind) -> String:
    if k == FaceKind.Plain:
        return "Plain"
    if k == FaceKind.Color:
        return "Color"
    if k == FaceKind.Platform:
        return "Platform"
    if k == FaceKind.Cjk:
        return "Cjk"
    return "Hinted"


def kind_opt(v: Optional[FaceKind]) -> String:
    if v:
        return "Some(" + kind_name(v.value()) + ")"
    return "None"


def kind_at(i: Int) -> FaceKind:
    if i == 0:
        return FaceKind.Plain
    if i == 1:
        return FaceKind.Color
    if i == 2:
        return FaceKind.Platform
    if i == 3:
        return FaceKind.Cjk
    return FaceKind.Hinted


def main():
    for i in range(5):
        var k = kind_at(i)
        var nxt = kind_at((i + 1) % 5)
        print("fk", i, kind_name(k), Int(k == k), Int(k == nxt))

    var d = GpuMaskScratch()
    print(
        "default max_rows", d.store.max_rows, "generation", d.store_generation(),
        "texels", len(d.texels), "bytes", len(d.bytes), "faces", len(d.face_kinds),
        "hints", len(d.hint_metrics),
    )
    var u = GpuMaskScratch.unbounded()
    print("unbounded max_rows", u.store.max_rows, "generation", u.store_generation())

    var st: UInt64 = 88172645463325252
    for i in range(1000):
        var r = draw(st)
        var rows = UInt32(r & 0xFFFFFFFF)
        var m = GpuMaskScratch.with_max_rows(rows)
        print("wmr", i, rows, m.store.max_rows, m.store_generation())

    var s = GpuMaskScratch()
    for i in range(1000):
        var font = draw(st)
        var index = UInt32(draw(st) & 0xFFFF)
        var kind = kind_at(Int(draw(st) % 5))
        var key = FaceKey(font & 0x7, index & 0x3)
        s.face_kinds[key] = kind
        var got = s.face_kinds.get(key)
        var probe = s.face_kinds.get(FaceKey(1, 0))
        print("fkey", i, len(s.face_kinds), kind_opt(got), kind_opt(probe), len(s.bytes))

    var t = GpuMaskScratch()
    for i in range(1000):
        var coords = draw(st)
        var hm: Optional[HintMetrics] = None
        if i % 3 != 0:
            hm = HintMetrics(1024.0, 500.0, 700.0, 900.0, Float64(i % 7))
        var hkey = HintKey(1, 0, coords & 0x3)
        t.hint_metrics[hkey] = hm
        var some = 0
        var stem = -1
        var got = t.hint_metrics.get(hkey)
        if got:
            var inner = got.value()
            if inner:
                some = 1
                stem = Int(inner.value().stem_height)
        print("hint", i, len(t.hint_metrics), some, stem, len(t.texels))
