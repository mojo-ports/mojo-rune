# Golden driver for shared types 86.50: prints DragAutoScroll.speed for the same 1000 generated cases as
# main.rs (xorshift64 stream, same pick rules, same four configs), in the same text format. Floats are
# printed as f32 bit patterns in hex.
#
# Run: `sh crates/rune_el/golden/shared_types_86_50/run.sh`.
from std.memory import bitcast

from rune_el.shared_types_86_50 import DragAutoScroll


struct Rng:
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x


def hex8(v: UInt32) -> String:
    var digits = String("0123456789abcdef")
    var out = String("")
    var shift = 28
    while shift >= 0:
        var d = Int((v >> UInt32(shift)) & 0xF)
        out += String(digits[byte=d])
        shift -= 4
    return out


def fb(v: Float32) -> String:
    return hex8(bitcast[DType.uint32](v))


def special(i: Int) -> Float32:
    # Same bit patterns as main.rs.
    if i == 0:
        return bitcast[DType.float32](UInt32(0x7FC00000))
    if i == 1:
        return bitcast[DType.float32](UInt32(0x7F800000))
    if i == 2:
        return bitcast[DType.float32](UInt32(0xFF800000))
    if i == 3:
        return bitcast[DType.float32](UInt32(0x80000000))
    if i == 4:
        return bitcast[DType.float32](UInt32(0x7F7FFFFF))
    if i == 5:
        return bitcast[DType.float32](UInt32(0xFF7FFFFF))
    return bitcast[DType.float32](UInt32(0x00000001))


def pick_f(mut r: Rng) -> Float32:
    var a = r.next()
    var b = r.next()
    if (a >> 20) % 12 == 0:
        return special(Int((a >> 32) % 7))
    var n = Int(b % 4001) - 2000
    return Float32(n) / 4.0


def pick_end(mut r: Rng, start: Float32) -> Float32:
    # Half the time an independent value; otherwise a finite end 0..99.75 points past the start.
    if r.next() % 2 == 0:
        return pick_f(r)
    return start + Float32(Int(r.next() % 400)) / 4.0


def config_of(i: Int) -> DragAutoScroll:
    if i == 0:
        return DragAutoScroll.default()
    if i == 1:
        return DragAutoScroll.new(20.0, 300.0).min_speed(50.0)
    if i == 2:
        return DragAutoScroll.new(64.0, 900.0).max_zone_fraction(0.25)
    return DragAutoScroll.disabled()


def main() raises:
    var r = Rng(0x9E3779B97F4A7C15)
    for _ in range(1000):
        var cfg = Int(r.next() % 4)
        var pointer = pick_f(r)
        var start = pick_f(r)
        var end = pick_end(r, start)
        var s = config_of(cfg).speed(pointer, start, end)
        print(String(cfg) + " " + fb(pointer) + " " + fb(start) + " " + fb(end) + " " + fb(s))
