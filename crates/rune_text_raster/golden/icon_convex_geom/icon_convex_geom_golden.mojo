# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/icon/convex/geom.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the SkPoint, Wang's formula and GrPathUtils flattening results for 2000 random point sets
and 400 curves, for diff against rust/main.rs. Floats are printed as their bit patterns.

Usage: sh crates/rune_text_raster/golden/icon_convex_geom/run.sh"""
from std.memory import bitcast
from rune_text_raster.icon.convex.geom import (
    V,
    cubic_log2,
    cubic_points,
    distance_to_segment_sqd,
    max_vertices,
    nearly_equal,
    nearly_zero,
    quadratic_log2,
    quadratic_points,
)


struct Rng(Movable):
    var st: UInt64

    def __init__(out self, seed: UInt64):
        self.st = seed

    def next(mut self) -> UInt64:
        var x = self.st
        x = x ^ (x << 13)
        x = x ^ (x >> 7)
        x = x ^ (x << 17)
        self.st = x
        return x

    def coord(mut self) -> Float32:
        return Float32(Int(self.next() % 1920) - 960) / 16.0

    def point(mut self) -> V:
        var x = self.coord()
        var y = self.coord()
        return V(x, y)

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


def bits(x: Float32) -> Int:
    return Int(bitcast[DType.uint32](x))


def tol_at(i: Int) -> Float32:
    if i % 4 == 0:
        return 0.25
    if i % 4 == 1:
        return 0.5
    if i % 4 == 2:
        return 1.0
    return 4.0


def prec_at(i: Int) -> Float32:
    if i % 4 == 0:
        return 0.25
    if i % 4 == 1:
        return 1.0
    if i % 4 == 2:
        return 2.0
    return 0.5


def main():
    var rng = Rng(0x9E3779B97F4A7C15)
    for i in range(2000):
        var a = rng.point()
        var b = rng.point()
        var c = rng.point()
        var d = rng.point()
        var length = abs(rng.coord()) * 0.5
        var v = a
        var ok = v.set_length(length)
        print("sl", Int(ok), bits(v.x), bits(v.y), bits(length))
        var w = b
        var ok2 = w.normalize()
        print("nz", Int(ok2), bits(w.x), bits(w.y))
        var side = 1 if i % 2 == 0 else -1
        var o = a.orthog(side)
        print("or", bits(o.x), bits(o.y))
        print("dot", bits(a.dot(b)), bits(a.cross(b)), bits(a.distance_sqd(c)))
        print("dseg", bits(distance_to_segment_sqd(a, b, c)))
        var prec = prec_at(i)
        print("qlog", Int(quadratic_log2(prec, a, b, c)))
        print("clog", Int(cubic_log2(prec, a, b, c, d)))
        print("mv", Int(max_vertices(UInt32(rng.below(14)))))
        print("nearly", Int(nearly_zero(a.x / 1000.0)), Int(nearly_zero(a.x / 16.0)), Int(nearly_equal(a.x, b.x)))
    for i in range(400):
        var a = rng.point()
        var b = rng.point()
        var c = rng.point()
        var d = rng.point()
        var tol = tol_at(i)
        var left = UInt32(rng.below(12))
        var out = List[V]()
        quadratic_points(a, b, c, tol * tol, out, left)
        var s = String("qpts ", len(out))
        for p in out:
            s += " " + String(bits(p.x)) + " " + String(bits(p.y))
        print(s)
        var out3 = List[V]()
        cubic_points(a, b, c, d, tol * tol, out3, left)
        var s3 = String("cpts ", len(out3))
        for p in out3:
            s3 += " " + String(bits(p.x)) + " " + String(bits(p.y))
        print(s3)
