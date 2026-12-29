# Port runtime helper (no upstream file).
#
# Behaviour tests for fn.mojo. Mojo destroys values ASAP, so handles whose
# counts are checked are used again at the end of their test.
from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_port_rt.`fn` import Fn0, Fn1, Fn2, FnMut1, RcFn0, RcFn1, RcFn2, fn0, fn1, fn2, fn_mut1


def forty_two() -> Int:
    return 42


def inc(x: Int) -> Int:
    return x + 1


def add(a: Int, b: Int) -> Int:
    return a + b


def bump(mut x: Int) -> None:
    x += 1


struct Ctx(Movable):
    var total: Int

    def __init__(out self):
        self.total = 0


def scale_into(k: Int, mut ctx: Ctx) -> Int:
    ctx.total *= k
    return ctx.total


struct Counted(Copyable, Movable):
    # Env that records its own drop. Only the original counts; copies do not.
    var k: Int
    var drops: ArcPointer[Int]
    var owner: Bool

    def __init__(out self, k: Int, drops: ArcPointer[Int]):
        self.k = k
        self.drops = drops
        self.owner = True

    def __init__(out self, *, copy: Self):
        self.k = copy.k
        self.drops = copy.drops.copy()
        self.owner = False

    def __deinit__(deinit self):
        if self.owner:
            self.drops[] += 1


def add_k(env: Counted, x: Int) -> Int:
    return x + env.k


def test_arity0() raises:
    var f = fn0(forty_two)
    assert_equal(f(), 42)
    var g = Fn0[Int, Int](7, _ident)
    assert_equal(g(), 7)


def _ident(k: Int) -> Int:
    return k


def test_arity1_and_list() raises:
    var l = List[Fn1[Int, Int]]()
    l.append(fn1(inc))
    l.append(fn1(_ident))
    assert_equal(l[0](1), 2)
    assert_equal(l[1](9), 9)


def test_arity2() raises:
    var f = fn2(add)
    assert_equal(f(2, 3), 5)


def _mul_add(k: Int, a: Int, b: Int) -> Int:
    return k * a + b


def test_captured_value() raises:
    var k = 10
    var f = Fn2[Int, Int, Int, Int](k, _mul_add)
    assert_equal(f(2, 3), 23)
    var copy = f.copy()
    assert_equal(copy(1, 1), 11)


def test_mut_argument() raises:
    var f = fn_mut1(bump)
    var x = 1
    f(x)
    f(x)
    assert_equal(x, 3)
    var g = FnMut1[Ctx, Int, Int](3, scale_into)
    var ctx = Ctx()
    ctx.total = 2
    assert_equal(g(ctx), 6)
    assert_equal(ctx.total, 6)


def test_rcfn_sharing_and_release() raises:
    var drops = ArcPointer[Int](0)
    var a = RcFn1[Int, Int, Counted](Fn1[Int, Int, Counted](Counted(5, drops), add_k))
    var b = a.copy()
    assert_equal(a.strong_count(), 2)
    assert_equal(a(1), 6)
    assert_equal(b(2), 7)
    var w = a.downgrade()
    _ = a^
    assert_equal(drops[], 0)
    assert_equal(b.strong_count(), 1)
    assert_true(w.upgrade())
    _ = b^
    assert_equal(drops[], 1)
    assert_false(w.upgrade())


def test_rcfn0_rcfn2() raises:
    var z = RcFn0[Int](fn0(forty_two))
    var z2 = z.copy()
    assert_equal(z2(), 42)
    assert_equal(z.strong_count(), 2)
    var t = RcFn2[Int, Int, Int](fn2(add))
    var t2 = t.copy()
    assert_equal(t(1, 2) + t2(3, 4), 10)
    assert_equal(t.strong_count(), 2)
    _ = z2^
    _ = t2^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
