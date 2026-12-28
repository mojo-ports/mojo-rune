# Golden driver: prints the same lines as the Rust printer in src/main.rs (run.sh diffs them).
from std.memory import bitcast
from rune_runtime.runtime.window_requests.presentation import (
    FitHold,
    FitWindow,
    Latched,
    Title,
    latched_current,
    latched_mark_applied,
    latched_seed,
    latched_set,
    latched_take_change,
    title_current,
    title_set,
    title_start,
    title_take_change,
)


struct Rng(Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def next(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s >> 16


def opt_s(o: Optional[String]) -> String:
    if o:
        return "Some(" + o.value() + ")"
    return "None"


def opt_i(o: Optional[Int]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def title_str(t: Title) -> String:
    match t:
        case Title.Unset():
            return "U"
        case Title.Shown(s):
            return "S:" + s
        case Title.Pending(s):
            return "P:" + s


def lat_str(l: Latched[Int]) -> String:
    match l:
        case Latched.Unset():
            return "U"
        case Latched.Applied(v):
            return "A:" + String(v)
        case Latched.Pending(applied, nxt):
            if applied:
                return "P:Some(" + String(applied.value()) + "):" + String(nxt)
            return "P:None:" + String(nxt)


def opt_f(o: Optional[Float32]) -> String:
    if o:
        return "Some(" + String(bitcast[DType.uint32](o.value())) + ")"
    return "None"


def hold_str(h: FitHold) -> String:
    match h:
        case FitHold.None_:
            return "N"
        case FitHold.Asked:
            return "A"
        case FitHold.Held:
            return "H"


def b2i(b: Bool) -> Int:
    return 1 if b else 0


def main():
    var heights: List[Float32] = [100.0, 100.5, 200.0, 0.25, 100.25, 64.0, 99.75]
    var strs: List[String] = ["", "a", "b", "title two"]
    var rng = Rng(12345)

    var t: Title = Title.Unset()
    for _ in range(2000):
        var op = rng.next() % 4
        var s = strs[rng.next() % 4]
        var name = String("none")
        if op == 0:
            title_start(t, s)
            name = "start"
        elif op == 1 or op == 2:
            title_set(t, s)
            name = "set"
        var change: Optional[String] = None
        if rng.next() % 2 == 0:
            change = title_take_change(t)
        print("T", name, title_str(t), opt_s(title_current(t)), opt_s(change))

    var l: Latched[Int] = Latched[Int].Unset()
    for _ in range(2000):
        var op = rng.next() % 6
        var v = rng.next() % 4
        var name = String("none")
        if op == 0:
            latched_seed(l, v)
            name = "seed"
        elif op == 1 or op == 2:
            latched_set(l, v)
            name = "set"
        elif op == 3:
            latched_mark_applied(l)
            name = "mark"
        var change: Optional[Int] = None
        if op >= 4:
            change = latched_take_change(l)
        var cur = latched_current(l)
        print("L", name, lat_str(l), opt_i(cur), opt_i(change))

    var w = FitWindow()
    for _ in range(2000):
        var op = rng.next() % 6
        var h = heights[rng.next() % 7]
        var c = heights[rng.next() % 7]
        var r = -1
        if op == 0:
            r = b2i(w.ask(h, c))
        elif op == 1:
            r = b2i(w.resized(h, c))
        elif op == 2:
            r = b2i(w.frame_holds())
        elif op == 3:
            r = b2i(w.take_held())
        elif op == 4:
            w.set_center_on_first_fit(h > 100.0)
        else:
            r = b2i(w.take_center_on_first_fit())
        print("F", op, r, opt_f(w.asked), hold_str(w.hold), "true" if w.center_on_first_fit else "false")
