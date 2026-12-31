# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/animated_clock/rust_driver (upstream animated/clock.rs, part 79.1).

Usage: sh crates/rune_image/golden/animated_clock/run.sh   (from the repo root)
Floats are printed as their IEEE bit patterns (decimal UInt64), so the diff is exact.
"""

from std.math import inf, nan
from rune_image.animated.clock import AnimClock, ClockSample, ClockStamp
from rune_image.animated.mod import at_ends


def bits(x: Float64) -> String:
    return String(UInt64(x.to_bits()))


def opt_bits(v: Optional[Float64]) -> String:
    if v:
        return bits(v.value())
    return String("-")


def b(x: Bool) -> String:
    return String("1") if x else String("0")


def sample_line(s: ClockSample) -> String:
    return bits(s.eff) + " " + bits(s.to_raw(s.eff + 0.5)) + " " + b(s.paused)


struct Lcg(Movable):
    var x: Int

    def __init__(out self, seed: Int):
        self.x = seed

    def next(mut self, m: Int) -> Int:
        self.x = (self.x * 1103515245 + 12345) & 0x7FFFFFFF
        return self.x % m


def scoped_stamp(step: Int) -> ClockStamp:
    """Stamps a clock that is dropped on return. The stamp must then report not running."""
    var c2 = AnimClock()
    var s = c2.stamp()
    # Mojo destroys a value after its last use, so c2 is read again here to keep it alive for the
    # check (Rust keeps it to the end of its block). An unpaused clock is never paused here.
    var alive = s.is_running() and not c2.is_paused()
    print(step, "scoped_alive", b(alive))
    return s^


def main():
    var rng = Lcg(12345)
    var c = AnimClock()
    var now: Float64 = 0.0
    var stamps = List[ClockStamp]()
    var last_sample = Optional[ClockSample]()
    for step in range(400):
        var op = rng.next(12)
        if op <= 3:
            now += Float64(rng.next(1000)) / 500.0
            var s = c.sample(now)
            last_sample = Optional[ClockSample](s)
            print(
                step, "sample", sample_line(s), b(c.is_paused()), b(c.is_frozen()),
            )
        elif op == 4:
            var p = rng.next(2) == 0
            var r = c.set_paused(p)
            print(step, "pause", b(p), b(r), b(c.is_paused()), b(c.is_frozen()))
        elif op == 5 or op == 6:
            stamps.append(c.stamp())
            print(step, "stamp", len(stamps))
        elif op == 7:
            var line = String(step) + " running "
            for i in range(len(stamps)):
                var st = stamps[i].copy()
                if i > 0:
                    line += " "
                line += b(st.is_running())
            print(line)
        elif op == 8:
            if last_sample:
                var s = last_sample.value()
                var d = s.eff + Float64(rng.next(500)) / 1000.0
                print(step, "to_raw", bits(s.to_raw(d)), bits(d))
            else:
                print(step, "to_raw none")
        elif op == 9:
            var bad: Float64 = nan[DType.float64]()
            if rng.next(2) != 0:
                bad = inf[DType.float64]()
            var s = c.sample(bad)
            last_sample = Optional[ClockSample](s)
            print(step, "sample_bad", sample_line(s))
        elif op == 10:
            var st = scoped_stamp(step)
            print(step, "scoped_dropped", b(st.is_running()))
        else:
            var t = Float64(rng.next(4000)) / 100.0
            var ends = List[Float64]()
            ends.append(0.5)
            ends.append(1.25)
            ends.append(2.0)
            var plays = Optional[Int]()
            if rng.next(2) != 0:
                plays = Optional[Int](2)
            var r = at_ends(ends, plays, t)
            print(step, "at_ends", r[0], opt_bits(r[1]))
    var final_eff = Optional[Float64]()
    if last_sample:
        final_eff = Optional[Float64](last_sample.value().eff)
    print("final", opt_bits(final_eff), len(stamps))
