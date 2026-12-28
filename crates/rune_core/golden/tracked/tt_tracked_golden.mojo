# Golden driver: prints the same lines as golden/tracked/main.rs (Rust Tracked) for diffing.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tracked.rs (golden)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_core.tracked.mod import TrackedState, Tracked, TrackedToken, shrink_tracked_slab


def tf(b: Bool) -> String:
    return "true" if b else "false"


def fmt_pairs(pairs: List[Tuple[UInt64, UInt64]]) -> String:
    var s = String("[")
    for i in range(len(pairs)):
        if i > 0:
            s += ","
        s += String(pairs[i][0]) + ":" + String(pairs[i][1])
    return s + "]"


def rnd(mut seed: UInt64, m: UInt64) -> UInt64:
    seed = (seed * 1103515245 + 12345) % 2147483648
    return (seed >> 16) % m


def main() raises:
    var st = TrackedState()
    var seed: UInt64 = 1
    var slots = List[Optional[Tracked[UInt32]]]()
    var tokens = List[Optional[TrackedToken]]()
    for _ in range(8):
        slots.append(None)
        tokens.append(None)
    for step in range(2000):
        var op = rnd(seed, 9)
        var i = Int(rnd(seed, 8))
        var v = UInt32(rnd(seed, 100))
        var j = Int(rnd(seed, 8))
        if op == 0:
            # Rust: the new value is built first, then the old one is dropped by the assignment.
            var fresh = Tracked[UInt32](v, st)
            var idn = fresh.get_id()
            var ver = fresh.version(st)
            if slots[i]:
                var dead = slots[i].take()
                dead^.release(st)
            slots[i] = Optional(fresh^)
            print(step, "new", i, "id=" + String(idn), "ver=" + String(ver))
        elif op == 1:
            if slots[i]:
                var c = slots[i].value().set(v, st)
                print(step, "set", i, tf(c), "ver=" + String(slots[i].value().version(st)))
            else:
                print(step, "none set", i)
        elif op == 2:
            st.begin()
            var x = String("-")
            if slots[i]:
                x = String(slots[i].value().get(st))
            if slots[j]:
                x += " " + String(slots[j].value().get(st))
            var pairs = st.end_generational()
            print(step, "scope", i, j, "x=" + x, fmt_pairs(pairs))
        elif op == 3:
            if slots[i]:
                slots[i].value().touch(st)
                print(step, "touch", i, "ver=" + String(slots[i].value().version(st)))
            else:
                print(step, "none touch", i)
        elif op == 4:
            if slots[i]:
                slots[i].value().get_mut(st) = v
                print(step, "write", i, "ver=" + String(slots[i].value().version(st)))
            else:
                print(step, "none write", i)
        elif op == 5:
            if slots[i]:
                var tk = slots[i].value().token()
                tokens[i] = Optional(tk)
                var dead = slots[i].take()
                dead^.release(st)
                print(step, "drop", i)
            else:
                print(step, "none drop", i)
        elif op == 6:
            if tokens[i]:
                var tk = tokens[i].value()
                st.begin()
                tk.record(st)
                var pairs = st.end_generational()
                print(
                    step, "tok", i, "id=" + String(tk.get_id()),
                    "ver=" + String(tk.version(st)), "rec=" + fmt_pairs(pairs),
                )
            else:
                print(step, "none tok", i)
        elif op == 7:
            st.begin()
            var r = st.pause()
            var inside = st.is_recording()
            if slots[i]:
                _ = slots[i].value().untracked()
            st.resume(r)
            if slots[j]:
                _ = slots[j].value().get(st)
            var pairs = st.end_generational()
            print(step, "pause", i, j, "inside=" + tf(inside), fmt_pairs(pairs))
        else:
            shrink_tracked_slab(st)
            print(step, "shrink")
