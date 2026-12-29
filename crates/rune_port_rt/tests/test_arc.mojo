# Port runtime helper (no upstream file).
#
# Mojo destroys a value right after its last use (ASAP), so every handle whose
# count is checked here is read again at the end of its test. This keeps the
# count checks meaningful.
from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_port_rt.arc import Arc, Weak


struct Counted(Copyable, Movable):
    # Only the original counts drops; copies made by get() do not.
    var id: Int
    var drops: ArcPointer[Int]
    var owner: Bool

    def __init__(out self, id: Int, drops: ArcPointer[Int]):
        self.id = id
        self.drops = drops
        self.owner = True

    def __init__(out self, *, copy: Self):
        self.id = copy.id
        self.drops = copy.drops.copy()
        self.owner = False

    def __deinit__(deinit self):
        if self.owner:
            self.drops[] += 1


def test_new_and_get() raises:
    var a = Arc[Int](41)
    assert_equal(a.get() + 1, 42)
    assert_equal(a.strong_count(), 1)
    assert_equal(a.weak_count(), 0)


def test_clone_counts() raises:
    var a = Arc[Int](7)
    var b = a.copy()
    var c = b.copy()
    assert_equal(a.strong_count(), 3)
    assert_equal(c.get(), 7)
    _ = c^
    assert_equal(a.strong_count(), 2)
    assert_equal(b.get(), 7)
    assert_equal(a.get(), 7)


def test_value_dropped_once_at_last_strong() raises:
    var drops = ArcPointer[Int](0)
    var a = Arc[Counted](Counted(1, drops.copy()))
    var b = a.copy()
    _ = a^
    assert_equal(drops[], 0)
    assert_equal(b.get().id, 1)
    _ = b^
    assert_equal(drops[], 1)


def test_weak_upgrade_while_alive() raises:
    var a = Arc[Int](5)
    var w = a.downgrade()
    assert_equal(a.weak_count(), 1)
    var up = w.upgrade()
    assert_true(Bool(up))
    assert_equal(w.strong_count(), 2)
    assert_equal(up.value().get(), 5)
    assert_equal(a.get(), 5)


def _weak_to_dead_value(drops: ArcPointer[Int]) -> Weak[Counted]:
    var a = Arc[Counted](Counted(2, drops.copy()))
    return a.downgrade()


def test_upgrade_none_after_last_strong() raises:
    var drops = ArcPointer[Int](0)
    var w = _weak_to_dead_value(drops.copy())
    assert_equal(drops[], 1)
    assert_equal(w.strong_count(), 0)
    assert_false(Bool(w.upgrade()))


def test_weak_copy_and_clone_counts() raises:
    var a = Arc[Int](3)
    var w1 = a.downgrade()
    var w2 = w1.copy()
    assert_equal(a.weak_count(), 2)
    _ = w2^
    assert_equal(a.weak_count(), 1)
    assert_equal(w1.strong_count(), 1)
    assert_equal(a.get(), 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
