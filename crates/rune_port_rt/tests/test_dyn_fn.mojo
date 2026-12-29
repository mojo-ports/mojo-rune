# Port runtime helper (no upstream file).
#
# Behaviour tests for dyn_fn.mojo: closures with different captured state, plain functions and
# fn.mojo explicit-env callbacks stored together, called, and dropped exactly once.
from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, TestSuite
from rune_port_rt.`fn` import Fn1, fn0, fn1, fn2, fn_mut1
from rune_port_rt.dyn_fn import (
    DynFn0,
    DynFn1,
    DynFn2,
    DynFnMut1,
    DynFn2Mut1,
    RcDynFn1,
    RcDynFn2Mut1,
    erase,
)


def double(x: Int) -> Int:
    return x * 2


@fieldwise_init
struct Scale(Copyable):
    var by: Int


def scale_by(env: Scale, x: Int) -> Int:
    return x * env.by


struct DropProbe(Copyable):
    """Counts its own destructions in a shared cell."""

    var drops: ArcPointer[Int]

    def __init__(out self, drops: ArcPointer[Int]):
        self.drops = drops

    def __init__(out self, *, copy: Self):
        self.drops = copy.drops

    def __deinit__(deinit self):
        self.drops[] += 1


struct Tx(Movable):
    var log: List[String]

    def __init__(out self):
        self.log = List[String]()


def test_mixed_env_types_in_one_list() raises:
    var k = 10
    var name = String("abc")

    def add_k(x: Int) {var k} -> Int:
        return x + k

    def add_len(x: Int) {var name} -> Int:
        return x + name.byte_length()

    var l = List[DynFn1[Int, Int]]()
    l.append(DynFn1[Int, Int](add_k))
    l.append(DynFn1[Int, Int](add_len))
    l.append(DynFn1[Int, Int](double))
    l.append(erase(Fn1[Int, Int, Scale](Scale(7), scale_by)))
    l.append(erase(fn1(double)))
    var got = List[Int]()
    for i in range(len(l)):
        got.append(l[i](1))
    assert_equal(got, [11, 4, 2, 7, 2])


def test_capture_is_by_value() raises:
    var k = 1

    def get_k() {var k} -> Int:
        return k

    var f = DynFn0[Int](get_k)
    k = 99
    assert_equal(f(), 1)
    assert_equal(k, 99)


def test_env_dropped_once() raises:
    var drops = ArcPointer[Int](0)
    var probe = DropProbe(drops)

    def touch(x: Int) {var probe^} -> Int:
        return x + probe.drops[] * 0

    var f = DynFn1[Int, Int](touch^)
    assert_equal(f(5), 5)
    var moved = f^
    assert_equal(moved(6), 6)
    var before = drops[]
    _ = moved^
    assert_equal(drops[], before + 1)


def test_rc_shared_and_released() raises:
    var drops = ArcPointer[Int](0)
    var probe = DropProbe(drops)

    def ident(x: Int) {var probe^} -> Int:
        return x + probe.drops[] * 0

    var a = RcDynFn1[Int, Int](DynFn1[Int, Int](ident^))
    var b = a.copy()
    assert_equal(a.strong_count(), 2)
    assert_equal(b(3), 3)
    var before = drops[]
    _ = a^
    assert_equal(drops[], before)
    assert_equal(b.strong_count(), 1)
    _ = b^
    assert_equal(drops[], before + 1)


def test_handler_shape_states_event_mut_tx() raises:
    # Upstream `Rc<dyn Fn(States, Event, &mut Tx)>`: two closures with different captures.
    var prefix = String("hit:")

    def on_hit(state: Int, ev: String, mut tx: Tx) {var prefix} -> None:
        tx.log.append(prefix + ev + String(state))

    var count = 3

    def on_count(state: Int, ev: String, mut tx: Tx) {var count} -> None:
        tx.log.append(String(state + count))

    var hs = List[RcDynFn2Mut1[Int, String, Tx, NoneType]]()
    hs.append(RcDynFn2Mut1(DynFn2Mut1[Int, String, Tx, NoneType](on_hit)))
    hs.append(RcDynFn2Mut1(DynFn2Mut1[Int, String, Tx, NoneType](on_count)))
    var tx = Tx()
    for h in hs:
        h(1, String("x"), tx)
    assert_equal(len(tx.log), 2)
    assert_equal(tx.log[0], "hit:x1")
    assert_equal(tx.log[1], "4")


def bump(mut x: Int) -> Int:
    x += 1
    return x


def test_mut_arg_and_erase_fnmut1() raises:
    var step = 5

    def add_step(mut x: Int) {var step} -> Int:
        x += step
        return x

    var l = List[DynFnMut1[Int, Int]]()
    l.append(DynFnMut1[Int, Int](add_step))
    l.append(erase(fn_mut1(bump)))
    var v = 0
    for i in range(len(l)):
        _ = l[i](v)
    assert_equal(v, 6)


def test_arity2() raises:
    var base = 100

    def add3(a: Int, b: Int) {var base} -> Int:
        return base + a + b

    var f = DynFn2[Int, Int, Int](add3)
    assert_equal(f(1, 2), 103)


def seven() -> Int:
    return 7


def mul(a: Int, b: Int) -> Int:
    return a * b


def test_erase_fn0_fn2() raises:
    var z = erase(fn0(seven))
    var m = erase(fn2(mul))
    assert_equal(z(), 7)
    assert_equal(m(3, 4), 12)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
