# Golden driver for the live store: a deterministic 10,000-step program over Live, Tween, Bound, LiveText and
# LiveRev. The same program is in the scratch Rust crate (scratchpad step56/rust_live); both print one line per
# step, and the outputs must be identical. Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/golden/golden_live.mojo
from std.memory import bitcast
from rune_core.live_store import LiveStore, wrap_inc
from rune_core.live import *
from rune_motion.spring import Spring
from rune_motion.curve import Anim


def next_rand(mut x: UInt64) -> UInt64:
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    return x


def f32_from_bits(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


def f64_from_bits(b: UInt64) -> Float64:
    return bitcast[DType.float64](b)


def f32_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def f64_bits(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


def b01(b: Bool) -> String:
    return "1" if b else "0"


def latch_str(op: Optional[LatchOp]) -> String:
    if not op:
        return "-"
    var o = op.value()
    if o.kind == LATCH_SNAP:
        return "S" + String(o.a)
    if o.kind == LATCH_SET:
        return "E" + String(o.a)
    if o.kind == LATCH_PULSE:
        return "P" + String(o.a) + "," + String(o.b) + "," + String(f64_bits(o.hold))
    return "M" + String(o.a) + "," + String(o.b)


def seen_str(b: Bound) -> String:
    if not b.seen_set:
        return "none"
    return String(b.seen_value) + ":" + String(b.seen_op)


def main() raises:
    comptime N = 10000
    var f32_table: List[UInt32] = [
        0x00000000, 0x80000000, 0x3F800000, 0xBFC00000, 0x40200000, 0x40400000,
        0x7149F2CA, 0xF149F2CA, 0x7F800000, 0xFF800000, 0x7FC00000, 0x3E800000,
        0x41200000, 0x41A00000,
    ]
    var f64_table: List[UInt64] = [
        0x7FF8000000000000, 0x0000000000000000, 0x4059000000000000, 0x4059200000000000,
        0x4059400000000000, 0x4059800000000000, 0x7FF0000000000000, 0xFFF0000000000000,
        0x3F50624DD2F1A9FC, 0x4000000000000000, 0x3FE0000000000000, 0x412E848000000000,
    ]
    var texts: List[String] = ["", "a", "b", "longer text"]
    var clock_ids: List[UInt64] = [1, 2]

    var s = LiveStore()
    var live = Live.new_f32(s, 0.0)
    var live4 = Live.new_lanes(s, SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0), 4)
    var bound_f = Bound.new(live.binding(), P_OPACITY)
    var tween = Tween.linear_f32(s, 10.0, 30.0, 2.0)
    var bound_t = Bound.new(tween.binding(), P_OPACITY)
    var text = LiveText.new(s, "")
    var seen_text = Optional[UInt128]()
    var rev = LiveRev.new(s)

    var x: UInt64 = 0x9E3779B97F4A7C15
    for step in range(N):
        var k = next_rand(x) % 16
        var a = Int(next_rand(x) % 14)
        var b = Int(next_rand(x) % 14)
        var t = Int(next_rand(x) % 12)
        var c = Int(next_rand(x) % 2)
        var clock = clock_ids[c]
        var now = f64_from_bits(f64_table[t])
        var va = f32_from_bits(f32_table[a])
        var vb = f32_from_bits(f32_table[b])
        var line = String(step) + " "
        if k == 0:
            var r = live.set_f32(s, va)
            line += "set " + b01(r) + " " + String(f32_bits(live.get_f32(s)))
        elif k == 1:
            var r = live.snap_f32(s, va)
            line += "snap " + b01(r) + " " + String(f32_bits(live.get_f32(s)))
        elif k == 2:
            var r = live.set_with_velocity_f32(s, va, vb)
            line += "vel " + b01(r) + " " + String(f32_bits(live.get_f32(s)))
        elif k == 3:
            var hold = next_rand(x) % 3000000
            var r = live.pulse_f32(s, va, vb, hold)
            line += "pulse " + b01(r) + " " + String(f32_bits(live.get_f32(s))) + " " + String(hold)
        elif k == 4:
            var e = encode_f32(va)
            if e:
                live.store_quiet_bits(s, e.value())
            line += "quiet " + String(f32_bits(live.get_f32(s)))
        elif k == 5:
            var r = bound_f.read(s, clock, now)
            line += "read " + latch_str(r[0]) + " " + b01(r[1]) + " seen=" + seen_str(bound_f)
        elif k == 6:
            var r = bound_f.peek_read(s, clock, now)
            line += "peek " + latch_str(r[0]) + " " + b01(r[1])
        elif k == 7:
            var r = bound_t.read(s, clock, now)
            line += "tread " + latch_str(r[0]) + " " + b01(r[1]) + " seen=" + seen_str(bound_t)
        elif k == 8:
            line += "tpeek " + String(f32_bits(bound_t.peek_f32_at(s, clock, now)))
        elif k == 9:
            bound_t.attach(s, clock, now)
            line += "tattach"
        elif k == 10:
            var r = text.set(s, texts[a % 4])
            line += "tset " + b01(r)
        elif k == 11:
            var r = text.set_instant(s, texts[b % 4])
            line += "tinst " + b01(r)
        elif k == 12:
            var rm = text.read_mode(s, seen_text)
            if rm[0]:
                line += "rmode " + rm[1] + " " + b01(rm[2])
            else:
                line += "rmode -"
        elif k == 13:
            line += "bump " + String(rev.bump(s))
        elif k == 14:
            var v = SIMD[DType.float32, 4](va, vb, va, vb)
            var r = live4.set_lanes(s, v, 4)
            var got = live4.get_lanes(s)
            line += "lanes " + b01(r) + " " + String(f32_bits(got[0])) + "," + String(f32_bits(got[1])) + "," + String(f32_bits(got[2])) + "," + String(f32_bits(got[3]))
        else:
            if (next_rand(x) & 1) == 1:
                bound_f.mark_seen_current(s)
            else:
                bound_f.mark_pending_set()
            line += "mark seen=" + seen_str(bound_f)
        print(line)
    print("final " + String(f32_bits(live.get_f32(s))) + " " + String(rev.get(s)) + " " + text.get(s))
