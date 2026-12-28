# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Sweep of place math printing f32 bit patterns; must match `step71_place` (Rust) exactly.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/golden_place_step71.mojo > place_mojo.txt
"""

from std.memory import bitcast
from rune_image.place import (
    Align,
    SurfaceFit,
    SurfacePlace,
    anchored,
    fit_in,
    image_rect,
    placement_scaled,
    source_point_for_fit,
    with_unscaled,
    F4,
)


@fieldwise_init
struct Lcg(Copyable):
    var s: UInt64

    def next(mut self) -> UInt64:
        self.s = self.s * UInt64(6364136223846793005) + UInt64(1442695040888963407)
        return self.s >> UInt64(33)


def hex32(v: Float32) -> String:
    var bits = bitcast[DType.uint32](v)
    var digits = "0123456789abcdef"
    var s = String()
    var shift = 28
    while shift >= 0:
        var nib = Int((bits >> UInt32(shift)) & UInt32(15))
        s += String(digits[byte=nib : nib + 1])
        shift -= 4
    return s


def rect_s(r: F4) -> String:
    return hex32(r[0]) + "," + hex32(r[1]) + "," + hex32(r[2]) + "," + hex32(r[3])


def align_of(k: UInt64) -> Align:
    if k == 0:
        return Align.Start
    if k == 1:
        return Align.Center
    return Align.End


def main() raises:
    var g = Lcg(UInt64(71))
    var scales: List[Float32] = [Float32(1.0), 2.0, 1.5, 0.75, 3.0]
    var snaps: List[Float32] = [Float32(0.0), 0.5, 1.0, 0.25]
    for i in range(4000):
        var fk = Int(g.next() % UInt64(4))
        var ax = align_of(g.next() % UInt64(3))
        var ay = align_of(g.next() % UInt64(3))
        var unscaled = (g.next() % UInt64(4)) == UInt64(0)
        var place = with_unscaled(anchored(ax, ay), unscaled)
        var ew = Float32(Int(g.next() % UInt64(8000))) / Float32(8.0)
        var eh = Float32(Int(g.next() % UInt64(8000))) / Float32(8.0)
        var iw = Int(g.next() % UInt64(3000)) + 1
        var ih = Int(g.next() % UInt64(3000)) + 1
        var scale = scales[Int(g.next() % UInt64(5))]
        var snap = snaps[Int(g.next() % UInt64(4))]
        var rx = Float32(Int(g.next() % UInt64(400))) / Float32(4.0)
        var ry = Float32(Int(g.next() % UInt64(400))) / Float32(4.0)
        var rect = F4(rx, ry, ew, eh)
        if fk == 0:
            var r = fit_in(Optional[SurfaceFit](), place, rect, (iw, ih), snap)
            print("fit_in", i, rect_s(r[0]), rect_s(r[1]))
            continue
        var fit: SurfaceFit
        if fk == 1:
            fit = SurfaceFit.Fit
        elif fk == 2:
            fit = SurfaceFit.Fill
        else:
            fit = SurfaceFit.Stretch
        var r2 = fit_in(Optional[SurfaceFit](fit), place, rect, (iw, ih), snap)
        print("fit_in", i, rect_s(r2[0]), rect_s(r2[1]))
        var pl = placement_scaled(fit, place, ew, eh, (iw, ih), scale)
        if pl:
            var rc = pl.value()
            print("plc", i, rect_s(rc[0]), rect_s(rc[1]))
        else:
            print("plc", i, "none")
        var sp = source_point_for_fit(
            Optional[SurfaceFit](fit), place, ew, eh, (iw, ih), (ew / Float32(3.0), eh / Float32(2.0)), scale, Float32(1.0), False
        )
        if sp:
            var p = sp.value()
            print("src", i, hex32(p[0]), hex32(p[1]))
        else:
            print("src", i, "none")
        var node = F4(rx, ry, max(ew, Float32(1.0)), max(eh, Float32(1.0)))
        if fk != 0:
            print("img", i, rect_s(image_rect(node, iw, ih, fit, place)))
