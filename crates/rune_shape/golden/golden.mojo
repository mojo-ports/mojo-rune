# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable bit-pattern output for the first path slice's Rust comparison.

Run from the repository root:
    pixi run mojo run --Werror --fp-mode contract=off -I shape shape/golden.mojo
"""
from std.memory import bitcast
from rune_shape.path import Path, V2


def emit(name: String, value: Float32):
    print(name, bitcast[DType.uint32](value))


def emit_sample(name: String, p: Path, distance: Float32) raises:
    var result = p.sample_at(distance)
    print(name + "_present", UInt32(1) if result else UInt32(0))
    if result:
        var s = result.value()
        emit(name + "_x", s.point[0])
        emit(name + "_y", s.point[1])
        emit(name + "_tx", s.tangent[0])
        emit(name + "_ty", s.tangent[1])
        emit(name + "_angle", s.angle)


def main() raises:
    var line = Path.new().move_to(V2(0.0, 0.0)).line_to(V2(3.0, 4.0)).line_to(V2(3.0, 8.0))
    emit("line_length", line.length())
    emit_sample("line_sample", line, 2.5)

    var square_points: List[V2] = [V2(0.0, 0.0), V2(10.0, 0.0), V2(10.0, 10.0), V2(0.0, 10.0)]
    var square = Path.new().polygon(square_points^)
    emit("square_length", square.length())
    emit_sample("square_sample", square, 35.0)

    var arc = Path.arc(V2(10.0, 20.0), 5.0, 0.0, 1.5707963705062866)
    emit("arc_length", arc.length())
    emit_sample("arc_sample", arc, arc.length() * 0.5)

    var quad = Path.new().move_to(V2(0.0)).quad_to(V2(5.0, 10.0), V2(10.0, 0.0))
    emit("quad_length", quad.length())
    print("quad_points", len(quad.subpaths[0].points))

    var cubic = Path.new().move_to(V2(0.0)).cubic_to(V2(0.0, 10.0), V2(10.0, 10.0), V2(10.0, 0.0))
    emit("cubic_length", cubic.length())
    print("cubic_points", len(cubic.subpaths[0].points))
