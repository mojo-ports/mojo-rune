# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels.rs (FrameInner).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CPU-only checks for `rune_image.frame_inner` (FrameInner, HeadRegistration, HeadRecord, HeadArena, Slot).

No upstream tests are ported here: the upstream pixels tests exercise threads, locks and GPU
uploads. These checks cover the behaviour 72.10 depends on: the Arc/Weak liveness that makes a head
evictable, shared mutable frame state, the reload latch, and the head arena index.
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_port_rt.arc import Arc, Weak
from rune_image.frame_inner import (
    FrameInner,
    HeadArena,
    HeadKey,
    HeadRecord,
    HeadRegistration,
    HeadState,
    Slot,
)
from rune_image.shared_types_72_1 import NO_HEAP, SlotExposure


def test_copies_share_mutable_state() raises:
    var a = FrameInner(7, 4, 2, 1)
    var b = a.copy()
    _ = b.bump_generation()
    assert_equal(a.generation(), 2)
    assert_equal(b.size()[0], 4)


def test_weak_frame_dies_with_last_arc() raises:
    var strong = Arc[FrameInner](FrameInner(9, 1, 1, 1))
    var weak = strong.downgrade()
    assert_true(weak.upgrade() is not None)
    _ = strong^
    assert_true(weak.upgrade() is None)


def test_gpu_only_reload_latches_once_per_episode() raises:
    var f = FrameInner(1, 2, 2, 1)
    f.set_on_reload_registered(True)
    assert_false(f.request_gpu_only_reload())
    f.mark_gpu_only_released()
    assert_true(f.is_gpu_only_reloadable())
    assert_true(f.request_gpu_only_reload())
    assert_false(f.request_gpu_only_reload())
    assert_true(f.needs_reload())
    assert_true(f.take_reload_requested())
    assert_false(f.needs_reload())
    f.rearm_gpu_only_reload()
    assert_true(f.request_gpu_only_reload())


def test_head_arena_insert_get_remove_reuses_slots() raises:
    var owner = Arc[FrameInner](FrameInner(3, 1, 1, 1))
    var arena = HeadArena()
    var key = HeadKey(5, 3)
    var rec = HeadRecord(1, 11, 64, 0, NO_HEAP, HeadState.resident(), owner.downgrade(), None, False)
    var slot = arena.insert(key, rec^)
    assert_equal(arena.len(), 1)
    assert_true(arena.contains(key))
    assert_equal(arena.get(key).value().alloc_id, 11)
    var removed = arena.remove(key)
    assert_equal(removed.value().bytes, 64)
    assert_equal(arena.len(), 0)
    var rec2 = HeadRecord(2, 12, 8, 0, NO_HEAP, HeadState.volatile(), owner.downgrade(), None, True)
    assert_equal(arena.insert(HeadKey(6, 3), rec2^), slot)
    assert_equal(owner.strong_count(), 1)


def test_head_arena_rejects_duplicate_key() raises:
    var owner = Arc[FrameInner](FrameInner(3, 1, 1, 1))
    var arena = HeadArena()
    var rec = HeadRecord(1, 1, 1, 0, NO_HEAP, HeadState.resident(), owner.downgrade(), None, False)
    _ = arena.insert(HeadKey(1, 1), rec.copy())
    var raised = False
    try:
        _ = arena.insert(HeadKey(1, 1), rec^)
    except:
        raised = True
    assert_true(raised)
    assert_equal(owner.strong_count(), 1)


def test_head_registration_upgrades_live_frame() raises:
    var owner = Arc[FrameInner](FrameInner(4, 8, 8, 1))
    var reg = HeadRegistration(2, 4, 1, 256, owner.downgrade(), None, None, False)
    var live = reg.live.upgrade()
    assert_true(live is not None)
    assert_equal(live.value().get().source_id, 4)
    assert_equal(owner.strong_count(), 1)


def test_slot_holds_weak_frame() raises:
    var owner = Arc[FrameInner](FrameInner(8, 1, 1, 1))
    var s = Slot(0, 0, 0, 4, 4, 1, 0, 1, 0, owner.downgrade(), SlotExposure(0, False), 0, False)
    assert_equal(s.page, 0)
    assert_true(s.live.upgrade() is not None)
    assert_equal(owner.strong_count(), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
