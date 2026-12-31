# Port runtime helper (no upstream file).
#
# Behaviour tests for the raising erased closures (dyn_fn.mojo) and unwind.mojo.
from std.memory import ArcPointer
from std.os import abort
from std.testing import assert_equal, assert_true, TestSuite
from rune_port_rt.dyn_fn import (
    DynFn0Raises,
    DynFn1Raises,
    DynFn2Raises,
    DynFn2Mut1Raises,
    RcDynFn0Raises,
    RcDynFn1Raises,
    RcDynFn2Raises,
    RcDynFn2Mut1Raises,
)
from rune_port_rt.unwind import caught, expect_abort


def test_mixed_captures_in_one_list() raises:
    var k = 10
    var name = String("abcd")

    def add_k(x: Int) raises {var k} -> Int:
        return x + k

    def add_len(x: Int) raises {var name} -> Int:
        if x < 0:
            raise Error("negative")
        return x + name.byte_length()

    var l = List[DynFn1Raises[Int, Int]]()
    l.append(DynFn1Raises[Int, Int](add_k))
    l.append(DynFn1Raises[Int, Int](add_len))
    assert_equal(l[0](1), 11)
    assert_equal(l[1](1), 5)
    var raised = False
    try:
        _ = l[1](-1)
    except e:
        raised = True
        assert_equal(String(e), "negative")
    assert_true(raised)


def make_adder(k: Int) -> DynFn1Raises[Int, Int]:
    def add(x: Int) raises {var k} -> Int:
        return x + k

    return DynFn1Raises[Int, Int](add)


def test_returned_closure() raises:
    var f = make_adder(100)
    assert_equal(f(5), 105)


struct Registry(Movable):
    var handler: Optional[RcDynFn1Raises[Int, NoneType]]

    def __init__(out self):
        self.handler = None


def test_reentrant_rc_handler() raises:
    var hits = ArcPointer[Int](0)
    var reg = ArcPointer(Registry())
    var reg2 = reg
    var hits2 = hits

    def h(x: Int) raises {var hits2, var reg2} -> None:
        hits2[] += x
        reg2[].handler = None  # replaces itself while running

    reg[].handler = RcDynFn1Raises[Int, NoneType](DynFn1Raises[Int, NoneType](h))
    # deliver: clone the Rc out, then call it
    var cur = reg[].handler.copy()
    assert_true(Bool(cur))
    cur.value()(5)
    assert_equal(hits[], 5)
    assert_true(not Bool(reg[].handler))
    reg2[].handler = None


def test_raise_through_erased_callback() raises:
    var n = 7

    def ok() raises {var n} -> Int:
        return n

    def bad() raises {var n} -> Int:
        if n == 7:
            raise Error("handler failed")
        return 0

    assert_equal(caught[Int]("ok handler", -1, ok), 7)
    assert_equal(caught[Int]("bad handler", -1, bad), -1)
    var e0 = DynFn0Raises[Int](bad)
    var r = RcDynFn0Raises[Int](e0^)
    var seen = False
    try:
        _ = r()
    except e:
        seen = True
    assert_true(seen)


def test_arity2_and_mut1_raises() raises:
    var base = 100

    def add3(a: Int, b: Int) raises {var base} -> Int:
        return base + a + b

    def push(a: Int, b: Int, mut c: List[Int]) raises {} -> Int:
        if a < 0:
            raise Error("neg")
        c.append(a + b)
        return len(c)

    var f = RcDynFn2Raises[Int, Int, Int](DynFn2Raises[Int, Int, Int](add3))
    assert_equal(f(1, 2), 103)
    var g = RcDynFn2Mut1Raises[Int, Int, List[Int], Int](
        DynFn2Mut1Raises[Int, Int, List[Int], Int](push)
    )
    var xs = List[Int]()
    assert_equal(g(1, 2, xs), 1)
    assert_equal(xs[0], 3)
    var seen = False
    try:
        _ = g(-1, 0, xs)
    except e:
        seen = True
    assert_true(seen)
    assert_equal(len(xs), 1)


def test_expect_abort_on_abort() raises:
    def boom() raises -> None:
        abort("simulated panic")

    expect_abort("abort", boom)
    expect_abort("abort msg", boom, stderr_contains="simulated panic")


def test_expect_abort_on_failed_assert() raises:
    def bad_assert() raises -> None:
        assert_equal(1, 2)

    expect_abort("assert", bad_assert)


def test_expect_abort_on_clean_exit() raises:
    def fine() raises -> None:
        pass

    var raised = False
    try:
        expect_abort("fine", fine)
    except e:
        raised = True
    assert_true(raised)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
