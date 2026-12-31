"""Step 57.24 explicit-state tests for tracked read scopes and their pooled frames."""

from std.collections import List
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.tracked.mod import (
    MAX_POOLED_FRAME_CAP,
    MAX_POOLED_FRAMES,
    ReadScope,
    Reads,
    Tracked,
    TrackedState,
    all_hold_generational,
    shrink_tracked_slab,
)
from rune_core.tracked.slab import CellKey


def read_and_drop_scope(mut st: TrackedState, mut cell: Tracked[Int]) raises:
    var scope = ReadScope(st)
    var _ = cell.get(st)
    assert_true(scope.active)


def read_then_raise(mut st: TrackedState, mut cell: Tracked[Int]) raises:
    var scope = ReadScope(st)
    var _ = cell.get(st)
    assert_true(scope.active)
    raise Error("intentional unwind")


def test_read_frames_reuse_nested_slots_and_finish_buffers() raises:
    var st = TrackedState()
    var a = Tracked[Int](1, st)
    var b = Tracked[Int](2, st)
    var c = Tracked[Int](3, st)

    var outer = ReadScope(st)
    var _ = a.get(st)
    var outer_ptr = Pointer[CellKey, MutAnyOrigin](to=st.frames[0].keys[0])
    var inner = ReadScope(st)
    var _ = b.get(st)
    var inner_ptr = Pointer[CellKey, MutAnyOrigin](to=st.frames[1].keys[0])
    var inner_reads = inner.finish()
    assert_equal(inner_reads.len(), 1)
    assert_equal(st.depth, 1)
    assert_equal(len(st.frames), 2)
    assert_equal(len(st.frames[1].keys), 0)
    var outer_reads = outer.finish()
    assert_equal(outer_reads.len(), 1)
    assert_equal(st.depth, 0)

    var outer2 = ReadScope(st)
    var _ = a.get(st)
    var outer_ptr2 = Pointer[CellKey, MutAnyOrigin](to=st.frames[0].keys[0])
    var inner2 = ReadScope(st)
    var _ = c.get(st)
    var inner_ptr2 = Pointer[CellKey, MutAnyOrigin](to=st.frames[1].keys[0])
    var inner_reads2 = Reads()
    inner2.finish_into(inner_reads2)
    var outer_reads2 = Reads()
    outer2.finish_into(outer_reads2)
    assert_true(outer_ptr == outer_ptr2)
    assert_true(inner_ptr == inner_ptr2)
    assert_equal(inner_reads2.len(), 1)
    assert_equal(outer_reads2.len(), 1)

    # `finish_into` reuses the caller's tracked-key buffer too.
    var result_ptr = Pointer[Tuple[CellKey, UInt64], MutAnyOrigin](to=outer_reads2.keys[0])
    var final_scope = ReadScope(st)
    var _ = a.get(st)
    final_scope.finish_into(outer_reads2)
    var result_ptr2 = Pointer[Tuple[CellKey, UInt64], MutAnyOrigin](to=outer_reads2.keys[0])
    assert_true(result_ptr == result_ptr2)


def test_scope_drop_and_error_unwind_restore_depth() raises:
    var st = TrackedState()
    var a = Tracked[Int](10, st)
    var b = Tracked[Int](20, st)
    var c = Tracked[Int](30, st)
    var outer = ReadScope(st)
    var _ = a.get(st)

    read_and_drop_scope(st, b)
    assert_equal(st.depth, 1)
    assert_equal(st.recording, 1)
    assert_equal(len(st.frames[1].keys), 0)

    var failed = False
    try:
        read_then_raise(st, b)
    except _:
        failed = True
    assert_true(failed)
    assert_equal(st.depth, 1)
    assert_equal(st.recording, 1)
    assert_equal(len(st.frames[1].keys), 0)

    var next = ReadScope(st)
    var _ = c.get(st)
    var next_reads = next.finish()
    assert_equal(next_reads.len(), 1)
    var all_reads = outer.finish()
    assert_equal(all_reads.len(), 1)
    assert_equal(st.depth, 0)
    assert_equal(st.recording, 0)


def test_recording_suppresses_consecutive_duplicates_and_finish_sorts_unique_keys() raises:
    var st = TrackedState()
    var a = Tracked[Int](1, st)
    var b = Tracked[Int](2, st)
    st.begin()
    for _ in range(5):
        var _ = a.get(st)
    assert_equal(len(st.frames[0].keys), 1)
    for _ in range(3):
        var _ = b.get(st)
    assert_equal(len(st.frames[0].keys), 2)
    for _ in range(2):
        var _ = a.get(st)
    assert_equal(len(st.frames[0].keys), 3)
    var reads = st.end_generational()
    assert_equal(len(reads), 2)
    assert_true(reads[0][0] < reads[1][0])
    assert_true(all_hold_generational(st, reads))


def test_frame_pool_caps_idle_bursts_and_shrink_trims_active_and_idle_state() raises:
    var st = TrackedState()
    var cells = List[Tracked[Int]]()
    for i in range(MAX_POOLED_FRAME_CAP + 16):
        cells.append(Tracked[Int](i, st))

    var scopes = List[ReadScope]()
    for _ in range(MAX_POOLED_FRAMES + 6):
        scopes.append(ReadScope(st))
    assert_equal(st.depth, MAX_POOLED_FRAMES + 6)
    assert_equal(len(st.frames), MAX_POOLED_FRAMES + 6)
    while len(scopes) > 0:
        var scope = scopes.pop()
        var _ = scope.finish()
    assert_equal(st.depth, 0)
    assert_equal(len(st.frames), MAX_POOLED_FRAMES)
    assert_true(st.frames.capacity() <= MAX_POOLED_FRAMES * 2)

    var wide = ReadScope(st)
    for i in range(MAX_POOLED_FRAME_CAP + 16):
        var _ = cells[i].get(st)
    var _ = wide.finish()
    assert_equal(len(st.frames[0].keys), 0)
    assert_true(st.frames[0].keys.capacity() <= MAX_POOLED_FRAME_CAP)

    var active = ReadScope(st)
    var _ = cells[0].get(st)
    var inner_a = ReadScope(st)
    var inner_b = ReadScope(st)
    inner_b.discard()
    inner_a.discard()
    st.frames[0].keys.reserve(32)
    shrink_tracked_slab(st)
    assert_equal(st.depth, 1)
    assert_equal(len(st.frames), 1)
    assert_equal(len(st.frames[0].keys), 1)
    assert_true(st.frames[0].keys.capacity() <= MAX_POOLED_FRAME_CAP)
    var active_reads = active.finish()
    assert_equal(active_reads.len(), 1)

    shrink_tracked_slab(st)
    assert_equal(st.depth, 0)
    assert_equal(len(st.frames), 0)
    assert_equal(st.frames.capacity(), 0)
    var after = ReadScope(st)
    var _ = cells[1].get(st)
    var after_reads = after.finish()
    assert_equal(after_reads.len(), 1)


def test_panic_unwind_truncates_frame_burst_when_last_scope_closes() raises:
    var st = TrackedState()
    var a = Tracked[Int](1, st)
    var b = Tracked[Int](2, st)
    var outer = ReadScope(st)
    var _ = a.get(st)
    try:
        var scopes = List[ReadScope]()
        for _ in range(MAX_POOLED_FRAMES + 1):
            scopes.append(ReadScope(st))
        var _ = b.get(st)
        raise Error("unwind burst")
    except _:
        pass
    assert_equal(st.depth, 1)
    assert_equal(len(st.frames), MAX_POOLED_FRAMES + 2)
    var _ = outer.finish()
    assert_equal(st.depth, 0)
    assert_equal(len(st.frames), MAX_POOLED_FRAMES)
    assert_equal(st.recording, 0)


def test_scope_finish_after_manual_empty_pop_is_idempotent() raises:
    var st = TrackedState()
    var a = Tracked[Int](7, st)
    var orphan = ReadScope(st)
    var _ = a.get(st)
    var _ = st.end_generational()
    assert_equal(st.depth, 0)
    assert_equal(st.recording, 0)
    orphan.discard()
    assert_equal(st.depth, 0)
    assert_equal(st.recording, 0)
    assert_false(st.is_recording())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
