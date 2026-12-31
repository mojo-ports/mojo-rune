# Golden driver: prints the same lines as golden/selector_inner/main.rs (Rust SelectorInner
# reference) for diffing. Ported from Rune (https://github.com/anomalyco/rune),
# crates/rune-core/src/selector/inner.rs (golden). Copyright (c) 2026 Anomaly, MIT License.
from rune_core.tracked.mod import Tracked
from rune_core.selector.inner import SelectorRuntime
from rune_core.selector.inner import SelectorInner
from rune_port_rt.dyn_fn import DynFn1Mut1Raises, DynFn2Raises, RcDynFn2Raises


def int_eq_fn() -> RcDynFn2Raises[Int, Int, Bool]:
    def equal_int(a: Int, b: Int) -> Bool:
        return a == b

    var raw = DynFn2Raises[Int, Int, Bool](equal_int)
    return RcDynFn2Raises[Int, Int, Bool](raw^)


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
    var st = SelectorRuntime()
    var a = Tracked[Int](1, st.tracked)
    var pa = Pointer(to=a)

    def scale_a(unit: NoneType, mut s: SelectorRuntime) raises {var pa} -> Int:
        return pa[].get(s.tracked) * 10

    def const_a(unit: NoneType, mut s: SelectorRuntime) raises {var pa} -> Int:
        _ = pa[].get(s.tracked)
        return 5

    def half_a(unit: NoneType, mut s: SelectorRuntime) raises {var pa} -> Int:
        return pa[].get(s.tracked) // 10 + 7

    var s1 = SelectorInner[Int](1, Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](scale_a)), Optional[RcDynFn2Raises[Int, Int, Bool]](int_eq_fn()))
    var s2 = SelectorInner[Int](2, Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](const_a)), Optional[RcDynFn2Raises[Int, Int, Bool]](int_eq_fn()))
    var s3 = SelectorInner[Int](3, Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](const_a)), None)
    var sa = SelectorInner[Int](4, Optional[DynFn1Mut1Raises[NoneType, SelectorRuntime, Int]](), None)
    var fa = DynFn1Mut1Raises[NoneType, SelectorRuntime, Int](half_a)

    show_pull("s1 start", s1.validated_rev(st))
    var r = s1.read_computed(st)
    show("s1 read1", s1, r[0].get(), r[1])
    r = s1.read_computed(st)
    show("s1 read2", s1, r[0].get(), r[1])
    show_pull("s1 pull", s1.validated_rev(st))
    var b = a.set(2, st.tracked)
    print("set a=2 bumped=" + tf(b))
    r = s1.read_computed(st)
    show("s1 read3", s1, r[0].get(), r[1])
    b = a.set(2, st.tracked)
    print("set a=2 bumped=" + tf(b))
    r = s1.read_computed(st)
    show("s1 read4", s1, r[0].get(), r[1])
    a.touch(st.tracked)
    print("touch a")
    r = s2.read_computed(st)
    show("s2 read1", s2, r[0].get(), r[1])
    a.touch(st.tracked)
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
    var q = sa.eval_adhoc(st, 1, fa, Optional[RcDynFn2Raises[Int, Int, Bool]](int_eq_fn()))
    show("sa key1", sa, q[0].get(), q[1])
    q = sa.eval_adhoc(st, 2, fa, Optional[RcDynFn2Raises[Int, Int, Bool]](int_eq_fn()))
    show("sa key2", sa, q[0].get(), q[1])
    q = sa.eval_adhoc(st, 2, fa, Optional[RcDynFn2Raises[Int, Int, Bool]](int_eq_fn()))
    show("sa key2 again", sa, q[0].get(), q[1])
    show_pull("sa pull", sa.validated_rev(st))
    a.touch(st.tracked)
    print("touch a")
    show_pull("sa pull2", sa.validated_rev(st))
    q = sa.eval_adhoc(st, 2, fa, Optional[RcDynFn2Raises[Int, Int, Bool]](int_eq_fn()))
    show("sa key2 third", sa, q[0].get(), q[1])
    s1.clear(st)
    print("clear s1")
    show_pull("s1 pull3", s1.validated_rev(st))
    r = s1.read_computed(st)
    show("s1 read6", s1, r[0].get(), r[1])
    r = s3.read_computed(st)
    show("s3 read1", s3, r[0].get(), r[1])
    a.touch(st.tracked)
    print("touch a")
    r = s3.read_computed(st)
    show("s3 read2", s3, r[0].get(), r[1])
