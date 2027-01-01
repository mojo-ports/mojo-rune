# Golden driver: prints the same lines as golden/el_tx/main.rs (upstream rune-el el/tx.rs,
# el/tx/wake.rs, el/tx/cold/custom.rs wake code). Floats are printed as their u64 bit patterns.
from std.math import inf, nan
from std.memory import bitcast

from rune_el.el.tx import Tx
from rune_el.el.tx.wake import KeyedWakeOp, WakeKey, normalize_wake_deadline


struct Lcg(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def nxt(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s


def two64() -> Float64:
    return Float64(18446744073709551616.0)


def due_value(r: UInt64) -> Float64:
    var kind = Int(r % 12)
    if kind == 0:
        return inf[DType.float64]()
    if kind == 1:
        return -inf[DType.float64]()
    if kind == 2:
        return nan[DType.float64]()
    if kind == 3:
        return Float64(-0.0)
    if kind == 4:
        return Float64(0.0)
    if kind == 5:
        return two64()
    if kind == 6:
        return Float64(18446744073709549568.0)
    if kind == 7:
        return Float64(1.0e300)
    if kind == 8:
        return Float64(31536000.0)
    if kind == 9:
        return Float64(10000000000.0)
    var k = Int((r // 12) % (UInt64(1) << 40))
    return (Float64(k) - Float64(1 << 38)) / 8.0


def clock_value(r: UInt64) -> Float64:
    var kind = Int(r % 9)
    if kind == 0:
        return Float64(0.0)
    if kind == 1:
        return Float64(1.5)
    if kind == 2:
        return Float64(-3.0)
    if kind == 3:
        return Float64(5.0)
    if kind == 4:
        return inf[DType.float64]()
    if kind == 5:
        return nan[DType.float64]()
    if kind == 6:
        return Float64(1.0e300)
    if kind == 7:
        return Float64(18446744073709549568.0)
    return Float64(31536000.0)


def after_value(r: UInt64) -> Float64:
    var k = Int((r // 15) % (UInt64(1) << 20))
    return Float64(k) / 8.0


def bits(x: Float64) -> String:
    var b: UInt64 = bitcast[DType.uint64](x)
    return String(b)


def opt_bits(x: Optional[Float64]) -> String:
    if x:
        return bits(x.value())
    return "none"


def wakes_str(tx: Tx) -> String:
    var out = String("")
    for i in range(len(tx.wakes)):
        if i > 0:
            out += ","
        out += bits(tx.wakes[i])
    return out


def op_str(op: KeyedWakeOp) -> String:
    match op:
        case KeyedWakeOp.At(d):
            return "A" + bits(d)
        case KeyedWakeOp.After(d):
            return "F" + bits(d)
        case _:
            return "C"


def entries_str(tx: Tx) -> String:
    var out = String("")
    if tx.cold:
        var keyed = tx.cold.value().keyed_wakes.copy()
        for i in range(len(keyed)):
            if i > 0:
                out += ","
            out += String(keyed[i].key.raw()) + ":" + op_str(keyed[i].op)
    return out


def main():
    var rng = Lcg(12345)

    for i in range(2000):
        var clock = clock_value(rng.nxt())
        var due = due_value(rng.nxt())
        var tx = Tx()
        tx.clock = clock
        tx.wake_at(due)
        print("W", i, "c=" + bits(clock), "d=" + bits(due), "wakes=[" + wakes_str(tx) + "]")

    for i in range(2000):
        var clock = clock_value(rng.nxt())
        var due = due_value(rng.nxt())
        var r = normalize_wake_deadline(due, clock)
        print("N", i, "c=" + bits(clock), "d=" + bits(due), "r=" + opt_bits(r))

    for i in range(800):
        var clock = clock_value(rng.nxt())
        var tx = Tx()
        tx.clock = clock
        var steps = 1 + Int(rng.nxt() % 8)
        for _ in range(steps):
            var r = rng.nxt()
            var key = WakeKey((r // 5) % 3)
            var sel = Int(r % 5)
            if sel == 0:
                tx.wake_at_key(key, due_value(rng.nxt()))
            elif sel == 1:
                tx.wake_after_key(key, after_value(rng.nxt()))
            elif sel == 2:
                tx.cancel_wake(key)
            elif sel == 3:
                tx.wake_at(due_value(rng.nxt()))
            else:
                var d = after_value(rng.nxt())
                tx.wake_at_key(key, d)
        var arm = 1 if tx.has_arming_wakes() else 0
        var imm = 1 if tx.has_immediate_wake(clock) else 0
        print(
            "K", i, "c=" + bits(clock), "keys=[" + entries_str(tx) + "]",
            "wakes=[" + wakes_str(tx) + "]", "arm=" + String(arm), "imm=" + String(imm),
        )
