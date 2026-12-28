# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/tls/tests.rs (11 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_tls.mojo
#
# Result: 2 of 11 ported. The port's LocalKey (tls/mod.mojo) is a single slot with get, set, replace
# and take; it has no per-thread storage, so only the single-threaded Cell/RefCell-style API is checked.
#
# Ported with deviations:
# - cell_refcell_and_debug_helpers_match_std: RefCell has no borrow in this port, so with_borrow and
#   with_borrow_mut are read (copy out) and set (copy back in). The Debug check (format contains
#   "LocalKey") is not ported: Mojo has no Debug output for LocalKey.
# - cell_and_refcell_set_skip_initializer_on_first_use: the std::thread wrapper is dropped (the body is
#   single-threaded). The Cell initializer is a sentinel (999), so a read that returned it would show
#   the initializer ran. Not checked: the drop counts (DROPS 1 after the replace, 2 at thread exit);
#   Mojo 1.3 here has no shared counter without a pointer helper, so only the values are compared.
#
# Not ported (reasons):
# - multi_thread_slot_assignment_and_isolation: thread rule (std::thread spawns; no threads in Mojo 1.3 here).
# - supports_over_300_distinct_slots_and_nested_reallocation: needs 320 thread-local statics and the
#   Android pthread-key bank; the port has no per-thread slots or bank.
# - panicking_initializer_recovers_to_uninit, set_during_initializing_panics_and_busy_sentinel_rejects_reentrancy:
#   unwinding (panic and catch_unwind).
# - recursive_init_returns_access_error: needs the AccessError state of a LocalKey being initialised
#   re-entrantly; the port has no AccessError.
# - zst_drop_runs_once_for_unit_and_aligned_types, lifo_teardown_allows_older_slot_access_and_runs_pass_two,
#   older_slot_destructor_handles_destroyed_newer_recording_and_scoped_slots: drop order at thread exit
#   (thread-local destructors); the port has no thread exit.
# - macro_supports_empty_mixed_attrs_visibility_and_parens: tests the thread_local! macro grammar;
#   Mojo has no macro_rules.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.tls.mod import LocalKey


def cell_init() -> Int:
    return 5


def ref_init() -> List[Int]:
    var v = List[Int]()
    v.append(1)
    return v^


def test_cell_refcell_and_debug_helpers_match_std() raises:
    var cell = LocalKey[Int, cell_init]()
    var refcell = LocalKey[List[Int], ref_init]()

    assert_equal(cell.get(), 5)
    cell.set(12)
    assert_equal(cell.replace(20), 12)
    assert_equal(cell.take(), 20)
    assert_equal(cell.get(), 0)

    var items = refcell.get()
    assert_equal(len(items), 1)
    items.append(2)
    refcell.set(items^)
    var old = refcell.replace(List[Int]())
    assert_equal(len(old), 2)
    assert_equal(old[0], 1)
    assert_equal(old[1], 2)
    var seven = List[Int]()
    seven.append(9)
    seven.append(8)
    seven.append(7)
    refcell.set(seven^)
    var taken = refcell.take()
    assert_equal(len(taken), 3)
    assert_true(len(refcell.get()) == 0)
    var forty_two = List[Int]()
    forty_two.append(42)
    refcell.set(forty_two^)
    var cloned = refcell.get()
    assert_equal(len(cloned), 1)
    assert_equal(cloned[0], 42)


def cell_sentinel_init() -> Int:
    return 999


struct Probe(Copyable, Defaultable, Movable):
    """A plain value for RefCell-style slots (the port's copies are not observable here)."""

    var v: Int

    def __init__(out self):
        self.v = 0

    def __init__(out self, v: Int):
        self.v = v


def refcell_empty_init() -> Probe:
    return Probe()


def test_cell_and_refcell_set_skip_initializer_on_first_use() raises:
    var cell = LocalKey[Int, cell_sentinel_init]()
    cell.set(77)
    assert_equal(cell.get(), 77)
    cell.set(88)
    assert_equal(cell.get(), 88)

    var refcell = LocalKey[Probe, refcell_empty_init]()
    refcell.set(Probe(10))
    assert_equal(refcell.get().v, 10)
    refcell.set(Probe(20))
    assert_equal(refcell.get().v, 20)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
