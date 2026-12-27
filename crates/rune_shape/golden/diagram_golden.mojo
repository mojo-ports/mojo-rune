# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/diagram.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for DiagramPathSpec (twin of gold/src/bin/dgold.rs).

Run: pixi run mojo run --Werror --fp-mode contract=off -I shape_stroke -I alloc -I core \
        shape_stroke/diagram_golden.mojo LO HI
"""
from std.math import inf, nan
from std.memory import bitcast
from std.sys import argv
from rune_shape.stroke_core import FillRule
from rune_shape.shape_gradient import F2, F4
from rune_shape.shape_diagram import (
    DiagramPathSpec, DiagramPathTransform, PathBudget, PathCommand, canonical_f32_bits,
    PAINT_GRADIENT, PAINT_PATTERN, PAINT_SOLID, FB_NONE,
)


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, s: UInt64):
        self.s = s

    def next(mut self) -> UInt32:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return UInt32(x >> 11)

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt32(n))

    def unit(mut self) -> Float32:
        return Float32(Int(self.next() % 65536)) / 65536.0


def hexn(b: UInt64, nibbles: Int) -> String:
    var digits = "0123456789abcdef"
    var out = String("")
    for i in range(nibbles - 1, -1, -1):
        out += String(digits[byte=Int((b >> UInt64(i * 4)) & 15)])
    return out


def h(v: Float32) -> String:
    return hexn(UInt64(v.to_bits()), 8)


def coord(mut r: Rng) -> Float32:
    var k = r.below(40)
    if k == 0:
        return nan[DType.float32]()
    if k == 1:
        return inf[DType.float32]()
    if k == 2:
        return 3.0e38
    if k == 3:
        return -0.0
    if k == 4:
        return 1.0e7 + r.unit()
    if k == 5:
        return -(r.unit() * 1.0e-4)
    return r.unit() * 200.0 - 50.0


def pt(mut r: Rng) -> F2:
    var x = coord(r)
    var y = coord(r)
    return F2(x, y)


def main() raises:
    var args = argv()
    var lo = Int(args[1])
    var hi = Int(args[2])
    for cs in range(lo, hi):
        var r = Rng(UInt64(cs) * UInt64(2654435761) + UInt64(88172645463325252))
        for _ in range(4):
            _ = r.next()
        var kind = r.below(5)
        var spec: DiagramPathSpec
        if kind == 0:
            var rx = r.unit() * 50.0
            var ry = r.unit() * 50.0
            var rw = r.unit() * 60.0 - 5.0
            var rh = r.unit() * 60.0
            var rad = r.unit() * 40.0 - 2.0
            spec = DiagramPathSpec.rounded_rect(F4(rx, ry, rw, rh), rad)
        elif kind == 1:
            var c0 = r.unit() * 50.0
            var c1 = r.unit() * 50.0
            var ex = r.unit() * 30.0 - 2.0
            var ey = r.unit() * 30.0
            spec = DiagramPathSpec.ellipse(F2(c0, c1), ex, ey)
        elif kind == 2:
            var n = r.below(8)
            var pts = List[F2]()
            for _ in range(n):
                var x = r.unit() * 100.0
                var y = r.unit() * 100.0
                pts.append(F2(x, y))
            spec = DiagramPathSpec.polygon(pts)
        else:
            var n = r.below(12)
            var cmds = List[PathCommand]()
            for _ in range(n):
                var ck = r.below(7)
                if ck == 0 or ck == 1:
                    cmds.append(PathCommand.move_to(pt(r)))
                elif ck == 2:
                    cmds.append(PathCommand.line_to(pt(r)))
                elif ck == 3:
                    var c = pt(r)
                    var p = pt(r)
                    cmds.append(PathCommand.quad_to(c, p))
                elif ck == 4:
                    var a = pt(r)
                    var b = pt(r)
                    var p = pt(r)
                    cmds.append(PathCommand.cubic_to(a, b, p))
                else:
                    cmds.append(PathCommand.close())
            spec = DiagramPathSpec(cmds^)
        if r.below(6) == 0:
            spec = spec.with_fill_rule(FillRule.EvenOdd)
        if r.below(8) == 0:
            spec = spec.with_tolerance(Float32(0.0) if r.below(2) == 0 else nan[DType.float32]())
        if r.below(10) == 0:
            spec = spec.with_stroked(True)
        var pk = r.below(12)
        if pk == 0:
            spec = spec.with_paint_kind(PAINT_GRADIENT)
        elif pk == 1:
            spec = spec.with_paint_kind(PAINT_PATTERN)
        if r.below(10) == 0:
            spec = spec.with_clip_or_mask(True)
        if r.below(10) == 0:
            spec = spec.with_anti_alias(False)
        var k = spec.key()
        var line = String(
            "d", cs, " n", len(spec.commands), " h", hexn(spec.contour_hash, 16), " tb", hexn(UInt64(k.tolerance_bits), 8),
            " f", 1 if k.fill_rule == FillRule.EvenOdd else 0, " fin", 1 if spec.finite else 0,
            " st", 1 if spec.stroked else 0, " pk", spec.paint_kind, " cl", 1 if spec.has_clip_or_mask else 0,
            " aa", 1 if spec.anti_alias else 0, " b",
        )
        if spec.has_bounds:
            var b = spec.bounds_v
            line += String('Some(["', h(b[0]), '", "', h(b[1]), '", "', h(b[2]), '", "', h(b[3]), '"])')
        else:
            line += "None"
        print(line)
        var tk = r.below(5)
        var tr: DiagramPathTransform
        if tk == 0:
            var a = r.unit() * 4.0
            var b = r.unit() * 4.0
            tr = DiagramPathTransform.from_scale_and_turn(a, b, False)
        elif tk == 1:
            var s = r.unit() * 4.0
            var s2 = s * (1.0 + r.unit() * 1.0e-5)
            tr = DiagramPathTransform.from_scale_and_turn(s, s2, False)
        elif tk == 2:
            tr = DiagramPathTransform.from_scale_and_turn(1.0, 1.0, True)
        elif tk == 3:
            tr = DiagramPathTransform.from_scale_and_turn(-1.0, nan[DType.float32](), False)
        else:
            tr = DiagramPathTransform.projective()
        var bud = PathBudget.default()
        if r.below(3) == 0:
            var bk = r.below(4)
            if bk == 0:
                bud.max_projected_area_px = nan[DType.float32]()
            elif bk == 1:
                bud.max_projected_area_px = 0.0
            elif bk == 2:
                bud.max_projected_area_px = 100.0
            else:
                bud.max_projected_area_px = 1.0e9
        var pre = spec.classify_preflight(tr, bud)
        if pre.reason == FB_NONE:
            print(String("pre", cs, " ok ", h(pre.scale)))
        else:
            print(String("pre", cs, " err ", pre.reason))
        var fl = spec.flatten_contours()
        var l2 = String("fl", cs, " c", len(fl))
        for i in range(len(fl)):
            l2 += String(" [", len(fl[i]))
            for j in range(len(fl[i])):
                l2 += String(" ", h(fl[i][j][0]), ",", h(fl[i][j][1]))
            l2 += "]"
        print(l2)
        var ok = r.below(5)
        var off: F2
        if ok == 0:
            off = F2(0.0, 0.0)
        elif ok == 1:
            off = F2(nan[DType.float32](), 1.0)
        elif ok == 2:
            off = F2(3.0e38, 0.0)
        else:
            var ox = r.unit() * 100.0 - 50.0
            var oy = r.unit() * 100.0 - 50.0
            off = F2(ox, oy)
        var svg = String("<")
        spec.write_svg_path_data(svg, off)
        print(String("svg", cs, " ", svg))
        var dx = r.unit() * 10.0 - 5.0
        var t = spec.translated(F2(dx, 0.0))
        var rad = r.unit() * 8.0 - 4.0
        var p0 = r.unit() * 30.0
        var p1 = r.unit() * 30.0
        var ro = spec.rotated(rad, F2(p0, p1))
        print(String(
            "tr", cs, " h", hexn(t.contour_hash, 16), " ", len(t.commands), " ro", cs, " h", hexn(ro.contour_hash, 16),
            " ", len(ro.commands), " eq", (1 if spec == t else 0) + 2 * (1 if spec == ro else 0),
        ))
        var us = tr.uniform_scale()
        print(String("bd", cs, " ", bud.effective_max_record_texels(), " ", h(us.value()) if us else String("-")))
