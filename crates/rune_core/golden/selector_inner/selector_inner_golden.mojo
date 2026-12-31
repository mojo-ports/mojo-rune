# Golden driver: prints the same lines as golden/selector_inner/main.rs (Rust SelectorInner
# reference) for diffing. Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-core/src/selector/inner.rs (golden). Copyright (c) 2026 Anomaly, MIT License.
from rune_core.tracked.mod import TrackedState, Tracked
from rune_core.selector.inner import SelectorInner
from rune_port_rt.dyn_fn import DynFnMut1


def tf(b: Bool) -> String:
    return "true" if b else "false"


def show(label: String, ref s: SelectorInner[Int], value: Int, changed: Bool):
    print(
        label
        + " value="
        + String(value)
        + " changed="
        + tf(changed)
        + " evals="
        + String(s.evaluations)
        + " checks="
        + String(s.validations)
        + " cutoffs="
        + String(s.cutoffs)
        + " rev="
        + String(s.output_rev)
        + " state="
        + s.state_label()
    )


def show_pull(label: String, pulled: Optional[UInt64]):
    if pulled:
        print(label + " pull=Some(" + String(pulled.value()) + ")")
    else:
        print(label + " pull=None")


def main() raises:
    var st = TrackedState()
    var a = Tracked[Int](1, st)
    var pa = Pointer(to=a)

    def scale_a(mut s: TrackedState) {var pa} -> Int:
        return pa[].get(s) * 10

    def const_a(mut s: TrackedState) {var pa} -> Int:
        _ = pa[].get(s)
        return 5

    def half_a(mut s: TrackedState) {var pa} -> Int:
        return pa[].get(s) // 10 + 7

    var s1 = SelectorInner[Int](1, Optional[DynFnMut1[TrackedState, Int]](DynFnMut1[TrackedState, Int](scale_a)), True)
    var s2 = SelectorInner[Int](2, Optional[DynFnMut1[TrackedState, Int]](DynFnMut1[TrackedState, Int](const_a)), True)
    var s3 = SelectorInner[Int](3, Optional[DynFnMut1[TrackedState, Int]](DynFnMut1[TrackedState, Int](const_a)), False)
    var sa = SelectorInner[Int](4, Optional[DynFnMut1[TrackedState, Int]](), True)
    var fa = DynFnMut1[TrackedState, Int](half_a)

    show_pull("s1 start", s1.validated_rev(st))
    var r = s1.read_computed(st)
    show("s1 read1", s1, r[0].get(), r[1])
    r = s1.read_computed(st)
    show("s1 read2", s1, r[0].get(), r[1])
    show_pull("s1 pull", s1.validated_rev(st))
    var b = a.set(2, st)
    print("set a=2 bumped=" + tf(b))
    r = s1.read_computed(st)
    show("s1 read3", s1, r[0].get(), r[1])
    b = a.set(2, st)
    print("set a=2 bumped=" + tf(b))
    r = s1.read_computed(st)
    show("s1 read4", s1, r[0].get(), r[1])
    a.touch(st)
    print("touch a")
    r = s2.read_computed(st)
    show("s2 read1", s2, r[0].get(), r[1])
    a.touch(st)
    print("touch a")
    r = s2.read_computed(st)
    show("s2 read2", s2, r[0].get(), r[1])
    r = s2.read_computed(st)
    show("s2 read3", s2, r[0].get(), r[1])
    s1.invalidate(st)
    print("invalidate s1")
    show_pull("s1 pull2", s1.validated_rev(st))
    r = s1.read_computed(st)
    show("s1 read5", s1, r[0].get(), r[1])
    var q = sa.eval_adhoc(st, 1, fa, True)
    show("sa key1", sa, q[0].get(), q[1])
    q = sa.eval_adhoc(st, 2, fa, True)
    show("sa key2", sa, q[0].get(), q[1])
    q = sa.eval_adhoc(st, 2, fa, True)
    show("sa key2 again", sa, q[0].get(), q[1])
    show_pull("sa pull", sa.validated_rev(st))
    a.touch(st)
    print("touch a")
    show_pull("sa pull2", sa.validated_rev(st))
    q = sa.eval_adhoc(st, 2, fa, True)
    show("sa key2 third", sa, q[0].get(), q[1])
    s1.clear(st)
    print("clear s1")
    show_pull("s1 pull3", s1.validated_rev(st))
    r = s1.read_computed(st)
    show("s1 read6", s1, r[0].get(), r[1])
    r = s3.read_computed(st)
    show("s3 read1", s3, r[0].get(), r[1])
    a.touch(st)
    print("touch a")
    r = s3.read_computed(st)
    show("s3 read2", s3, r[0].get(), r[1])
