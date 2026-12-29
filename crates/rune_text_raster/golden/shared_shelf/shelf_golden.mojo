# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas/shelf.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Drives `Shelf` with the same xorshift operation stream as rust/src/main.rs and prints the
state after every step, for diff against the Rust output.

Usage: sh crates/rune_text_raster/golden/shared_shelf/run.sh
"""

from rune_text_raster.shared.shelf import Shelf, Use

comptime CASES: Int = 1000
comptime STEPS: Int = 120


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _below(mut s: UInt64, n: UInt64) -> UInt64:
    return _next(s) % n


@fieldwise_init
struct Placed(Copyable, ImplicitlyCopyable):
    var x: UInt32
    var y: UInt32
    var w: UInt32
    var h: UInt32


def _use_name(u: Use) -> String:
    if u == Use.Idle:
        return "idle"
    if u == Use.LastFrame:
        return "last"
    return "this"


def _state(s: Shelf) -> String:
    var rows = String("none")
    var ur = s.used_rows()
    if ur:
        var pair = ur.value()
        rows = String(pair[0]) + " " + String(pair[1])
    return (
        "x=" + String(s.x)
        + " y=" + String(s.y)
        + " h=" + String(s.h)
        + " used=" + _use_name(s.used)
        + " full=" + (String(1) if s.full else String(0))
        + " evicted=" + (String(1) if s.evicted else String(0))
        + " age=" + String(s.age)
        + " live=" + String(s.live_texels)
        + " packed=" + String(s.packed_texels)
        + " last=" + String(s.last_active_live_texels_value())
        + " ne=" + (String(1) if s.non_empty() else String(0))
        + " rows=" + rows
    )


def main():
    var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
    for c in range(CASES):
        # Every fourth case never resets and uses large masks, so shelves fill up and alloc returns None.
        var quiet = c % 4 == 0
        var age0 = _below(rng, 1000)
        var shelf = Shelf(age0)
        var placed = List[Placed]()
        print("case", c, "age", age0)
        for step in range(STEPS):
            var op = _below(rng, 64)
            if quiet and op >= 61:
                op = op % 61
            if op <= 55:
                var c4 = _below(rng, 3)
                var cap: UInt64 = 300 if (c4 == 0 or quiet) else 40
                var w = UInt32(1 + _below(rng, cap))
                var h = UInt32(1 + _below(rng, cap))
                var r = shelf.alloc(w, h)
                if r:
                    var pos = r.value()
                    placed.append(Placed(pos[0], pos[1], w, h))
                    print("step", step, "alloc", w, h, "=>", pos[0], pos[1])
                else:
                    print("step", step, "alloc", w, h, "=> none")
            elif op >= 56 and op <= 59:
                if len(placed) == 0:
                    print("step", step, "forget none")
                else:
                    var idx = Int(_below(rng, UInt64(len(placed))))
                    var g = placed.pop(idx)
                    shelf.forget(UInt16(g.x), UInt16(g.y), g.w * g.h)
                    print("step", step, "forget", g.x, g.y, g.w * g.h)
            elif op == 60:
                shelf.end_frame()
                print("step", step, "end_frame")
            elif op == 61:
                var age = _below(rng, 1000)
                shelf.reset_keeping_capacity(age)
                placed.clear()
                print("step", step, "reset_keeping_capacity", age)
            elif op == 62:
                shelf.trim_unused()
                print("step", step, "trim_unused")
            else:
                var age = _below(rng, 1000)
                shelf.reset(age)
                placed.clear()
                print("step", step, "reset", age)
            print(_state(shelf))
