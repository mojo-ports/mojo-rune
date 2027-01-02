# Tests for rune_thread.isolate (no upstream file): the catch_unwind / should_panic stand-ins.
from std.os import abort
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_thread.isolate import ChildOutcome, PANIC_EXIT, catch_raise, run_isolated
from rune_thread.thread import read_int, write_int


def body_ok(ctx: Int) raises:
    write_int(ctx, 7)


def body_raises(ctx: Int) raises:
    write_int(ctx, 9)
    raise Error("simulated spawn panic")


def body_aborts(ctx: Int) raises:
    write_int(ctx, 11)
    abort("persistent startup panic")


def test_completed_body_reports_success_and_leaves_parent_state() raises:
    var cell = List[Int](length=1, fill=0)
    var out = run_isolated[body_ok](Int(cell.unsafe_ptr()))
    assert_true(out.completed())
    assert_false(out.panicked())
    assert_equal(out.exit_code, 0)
    # The child wrote its copy of the memory; the parent's cell is unchanged.
    assert_equal(cell[0], 0)


def test_raise_in_child_is_a_panic_with_payload() raises:
    var cell = List[Int](length=1, fill=0)
    var out = run_isolated[body_raises](Int(cell.unsafe_ptr()))
    assert_true(out.panicked())
    assert_equal(out.exit_code, PANIC_EXIT)
    assert_equal(out.signal, 0)
    assert_true(out.message_contains("simulated spawn panic"))
    assert_equal(cell[0], 0)


def test_abort_in_child_is_a_panic_with_message() raises:
    var cell = List[Int](length=1, fill=0)
    var out = run_isolated[body_aborts](Int(cell.unsafe_ptr()))
    assert_true(out.panicked())
    assert_equal(out.exit_code, -1)
    assert_true(out.signal != 0)
    assert_true(out.message_contains("persistent startup panic"))
    assert_equal(cell[0], 0)


def test_catch_raise_returns_payload_and_keeps_mutations() raises:
    var cell = List[Int](length=1, fill=0)
    var addr = Int(cell.unsafe_ptr())
    assert_false(Bool(catch_raise[body_ok](addr)))
    assert_equal(read_int(addr), 7)
    var err = catch_raise[body_raises](addr)
    assert_true(Bool(err))
    assert_true("simulated spawn panic" in err.value())
    # In-process: state written before the raise stays, as after a Rust unwind.
    assert_equal(read_int(addr), 9)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
