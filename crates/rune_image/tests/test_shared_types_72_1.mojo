# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/slots.rs and
# crates/rune-image/src/residency/heap.rs. Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared-types check for part 72.1, first slice (LruKey, NO_HEAP, SlotKey, SlotExposure, TailPageMeta).

The sweeps replay scratch Rust printers (verbatim copies of `SlotExposure`, of the tuple ordering of
`LruKey`, and of `TailPageMeta` with `BlockFormat::level_byte_len`). The printer writes 772 lines; the test rebuilds the same lines and checks
their count and FNV-1a 64 hash against the printer's output. Equal hashes mean identical text.

Not ported in 72.1 (reasons; the markers are also at the end of shared_types_72_1.mojo):
- closure-based (`impl FnMut` arguments): HeadArena, Slots::retain,
  Slots::move_slot/insert/remove, dispatch_gpu_upload, svg_rgba_with_size*, rasterize_in_browser.
- Arc/Weak-based: AnimTrack, PendingData::StreamFrame, SvgRasterOptions, DefaultSvgFonts,
  GpuUploadPayload, GpuPinSet.
- need later parts: Slot and Slots struct (FrameInner, ImagePage), PendingData::Frame,
  PendingWrite, can_retain_undrawn_head, migrate_scope, decode_input_web,
  from_url items, set_default_svg_fonts and the other svg_* functions.
Upstream tests ported: indexed_min_heap_edge_cases_and_invariants and indexed_min_heap_matches_btreemap_under_random_ops_and_skips (residency/heap_tests.rs; the BTreeMap model is a linear list).
"""

from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_port_rt.`fn` import Fn2
from rune_image.blocks import BlockFormat, astc_format, bc7_format
from rune_image.lib import ImageError
from rune_image.shared_types_72_1 import (
    DecodeFailure,
    GpuHeadControl,
    GpuHeadControlImpl,
    IndexedMinHeap,
    make_gpu_head_control,
    LruKey,
    NO_HEAP,
    SlotExposure,
    SlotKey,
    TailPageMeta,
    tail_page_dimensions,
    tail_page_logical_bytes,
)


def name(e: SlotExposure) -> String:
    if e.tag == UInt8(0):
        return "Cold"
    if e.tag == UInt8(1):
        return "Off"
    if e.tag == UInt8(2):
        return "Vis"
    if e.on_screen:
        return "Set1"
    return "Set0"


def b8(v: Bool) -> String:
    if v:
        return "1"
    return "0"


def all_states() -> List[SlotExposure]:
    var out = List[SlotExposure]()
    out.append(SlotExposure.cold())
    out.append(SlotExposure.offscreen_touched())
    out.append(SlotExposure.visible_touched())
    out.append(SlotExposure.settled(True))
    out.append(SlotExposure.settled(False))
    return out^


def fnv1a(text: String) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for b in text.as_bytes():
        h = h ^ UInt64(b)
        h = h * UInt64(0x100000001B3)
    return h


def sweep_text() -> String:
    var out = String()
    for s in all_states():
        var base = name(s)
        out += base + " is_touched=" + b8(s.is_touched()) + " is_shown=" + b8(s.is_shown())
        out += " is_active=" + b8(s.is_active()) + "\n"
        for bi in range(2):
            var b = bi == 1
            var t = s
            var r = t.touch(b)
            out += base + " touch(" + b8(b) + ")=" + b8(r) + " -> " + name(t) + "\n"
            var f = s
            var fr = f.finish_frame()
            out += base + " finish=" + b8(fr) + " -> " + name(f) + "\n"
            var so = s
            so.set_settled_on_screen(b)
            out += base + " set(" + b8(b) + ") -> " + name(so) + "\n"
        var c = s
        c.clear_shown()
        out += base + " clear -> " + name(c) + "\n"
    for bi in range(2):
        var b = bi == 1
        out += "from_touched(" + b8(b) + ") -> " + name(SlotExposure.from_touched(b)) + "\n"
    var vals = List[UInt64]()
    vals.append(0)
    vals.append(1)
    vals.append(2)
    for a in vals:
        for bb in vals:
            for c in vals:
                for d in vals:
                    for e in vals:
                        for f in vals:
                            var k1 = LruKey(a, bb, c)
                            var k2 = LruKey(d, e, f)
                            out += (
                                "lt (" + String(a) + ", " + String(bb) + ", " + String(c)
                                + ") (" + String(d) + ", " + String(e) + ", " + String(f)
                                + ") = " + b8(k1.lt(k2)) + "\n"
                            )
    out += "NO_HEAP=" + String(NO_HEAP) + "\n"
    return out


def tail_meta_text() -> String:
    """Replays the scratch Rust printer of `TailPageMeta` (69 lines): Rgba8, then 17 block formats
    (14 valid ASTC, 2 invalid ASTC, BC7) times the (srgb, premultiplied) flags."""
    var out = String()
    var r = TailPageMeta.rgba8()
    var rd = tail_page_dimensions(r)
    out += "rgba8 " + String(rd[0]) + " " + String(rd[1]) + " " + String(tail_page_logical_bytes(r)) + "\n"
    var sizes = List[Tuple[Int, Int]]()
    sizes.append((4, 4))
    sizes.append((5, 4))
    sizes.append((5, 5))
    sizes.append((6, 5))
    sizes.append((6, 6))
    sizes.append((8, 5))
    sizes.append((8, 6))
    sizes.append((8, 8))
    sizes.append((10, 5))
    sizes.append((10, 6))
    sizes.append((10, 8))
    sizes.append((10, 10))
    sizes.append((12, 10))
    sizes.append((12, 12))
    sizes.append((3, 3))
    sizes.append((7, 7))
    for i in range(len(sizes) + 1):
        var label: String
        var fmt: BlockFormat
        if i == len(sizes):
            label = "bc7"
            fmt = bc7_format()
        else:
            var w = sizes[i][0]
            var h = sizes[i][1]
            label = "astc " + String(w) + "x" + String(h)
            fmt = astc_format(w, h)
        for sbi in range(2):
            for pbi in range(2):
                var m = TailPageMeta.block(fmt, sbi == 1, pbi == 1)
                var d = tail_page_dimensions(m)
                out += (
                    label + " s" + String(sbi) + " p" + String(pbi) + " " + String(d[0]) + " "
                    + String(d[1]) + " " + String(tail_page_logical_bytes(m)) + "\n"
                )
    return out


def test_tail_page_meta_matches_rust_printer() raises:
    var text = tail_meta_text()
    var lines = 0
    for b in text.as_bytes():
        if b == UInt8(10):
            lines += 1
    assert_equal(lines, 69)
    assert_equal(String(fnv1a(text)), String(UInt64(0x59644040745C7D44)))


def test_tail_page_meta_equality() raises:
    var a = TailPageMeta.block(astc_format(4, 4), True, False)
    assert_true(a == TailPageMeta.block(astc_format(4, 4), True, False))
    assert_false(a == TailPageMeta.block(astc_format(4, 4), False, False))
    assert_false(a == TailPageMeta.rgba8())
    assert_true(TailPageMeta.rgba8() == TailPageMeta.rgba8())


def test_sweep_matches_rust_printer() raises:
    var text = sweep_text()
    var lines = 0
    for b in text.as_bytes():
        if b == UInt8(10):
            lines += 1
    assert_equal(lines, 772)
    assert_equal(String(fnv1a(text)), String(UInt64(0xEBB3C1D3C83ADFD4)))


def decode_failure_text() -> String:
    """Replays the scratch Rust printer of `DecodeFailure` (1000 lines): 500 messages, each through
    `not_found` (`nf`) and `From<ImageError>` (`from`); fields are message, Display, byte length, flag."""
    var pats = List[String]()
    pats.append("")
    pats.append("x")
    pats.append("a b")
    pats.append("\u00e9t\u00e9")
    pats.append("KTX 20 \"quoted\"")
    pats.append("end.")
    var out = String()
    for i in range(500):
        var msg = "m" + String(i) + "_" + pats[i % 6]
        var nf = DecodeFailure.missing(msg)
        out += "nf|" + msg + "|" + nf.error.message + "|" + String(len(nf.error.message.as_bytes())) + "|" + b8(nf.not_found) + "\n"
        var fr = DecodeFailure.from_error(ImageError(msg))
        out += "from|" + msg + "|" + fr.error.message + "|" + String(len(fr.error.message.as_bytes())) + "|" + b8(fr.not_found) + "\n"
    return out


def test_decode_failure_matches_rust_printer() raises:
    var text = decode_failure_text()
    var lines = 0
    for b in text.as_bytes():
        if b == UInt8(10):
            lines += 1
    assert_equal(lines, 1000)
    assert_equal(String(fnv1a(text)), String(UInt64(0x432BE0160B85DA9B)))


def test_decode_failure_flags() raises:
    assert_true(DecodeFailure.missing("gone").not_found)
    assert_false(DecodeFailure.from_error(ImageError("bad")).not_found)
    assert_equal(DecodeFailure.missing("gone").error.message, "gone")


def test_no_heap_is_u32_max() raises:
    assert_equal(Int(NO_HEAP), 4294967295)


def test_lru_key_lexicographic() raises:
    assert_true(LruKey(1, 9, 9).lt(LruKey(2, 0, 0)))
    assert_true(LruKey(1, 1, 9).lt(LruKey(1, 2, 0)))
    assert_true(LruKey(1, 1, 1).lt(LruKey(1, 1, 2)))
    assert_false(LruKey(1, 1, 1).lt(LruKey(1, 1, 1)))


def test_slot_key_eq_and_hash() raises:
    var a = SlotKey(7, 3)
    assert_true(a == SlotKey(7, 3))
    assert_false(a == SlotKey(7, 4))
    assert_equal(hash(a), hash(SlotKey(7, 3)))


def test_touch_upgrades_offscreen() raises:
    var e = SlotExposure.cold()
    assert_false(e.touch(False))
    assert_true(e == SlotExposure.offscreen_touched())
    assert_true(e.touch(True))
    assert_true(e == SlotExposure.visible_touched())


def record_pos(pos_of: ArcPointer[List[UInt32]], slot: UInt32, pos: UInt32):
    """Rust `set_pos` closure: stores the heap position of `slot` (`NO_HEAP` on removal)."""
    pos_of[][Int(slot)] = pos


def new_pos_table() -> ArcPointer[List[UInt32]]:
    var t = List[UInt32]()
    for _ in range(8):
        t.append(NO_HEAP)
    return ArcPointer[List[UInt32]](t^)


def check_positions(heap: IndexedMinHeap, pos_of: ArcPointer[List[UInt32]]) raises:
    """Every live entry's recorded position equals its index in the heap array."""
    for i in range(len(heap.entries)):
        assert_equal(pos_of[][Int(heap.entries[i].slot)], UInt32(i))


def test_indexed_min_heap_order_and_positions() raises:
    var pos_of = new_pos_table()
    var heap = IndexedMinHeap()
    var keys = List[UInt64]()
    for k in [5, 1, 7, 3, 6, 2]:
        keys.append(UInt64(k))
    for i in range(len(keys)):
        var f = Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](
            pos_of, record_pos
        )
        heap.push(LruKey(keys[i], 0, UInt64(i)), UInt32(i), f)
    check_positions(heap, pos_of)
    assert_equal(heap.peek_slot().value(), UInt32(1))

    # update slot 2 (key 7) to the smallest key: it must become the new minimum.
    var upd = Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)
    heap.update_key(pos_of[][2], LruKey(0, 0, 2), upd)
    check_positions(heap, pos_of)
    assert_equal(heap.peek_slot().value(), UInt32(2))

    # pop returns keys in ascending order and clears the popped slots' positions.
    var last = UInt64(0)
    var popped = 0
    while True:
        var pf = Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)
        var got = heap.pop(pf)
        if not got:
            break
        var e = got.value()
        assert_true(last <= e.key.last_touch)
        last = e.key.last_touch
        assert_equal(pos_of[][Int(e.slot)], NO_HEAP)
        popped += 1
    assert_equal(popped, 6)


def setter(pos_of: ArcPointer[List[UInt32]]) -> Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]]:
    return Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)


def model_index(keys: List[LruKey], key: LruKey) -> Int:
    """Index of `key` in the model (linear stand-in for the Rust BTreeMap), or -1."""
    for i in range(len(keys)):
        if keys[i] == key:
            return i
    return -1


def assert_heap_invariants(
    heap: IndexedMinHeap,
    pos_of: ArcPointer[List[UInt32]],
    model_keys: List[LruKey],
    model_slots: List[UInt32],
) raises:
    """Rust `assert_heap_invariants`: sizes, back-indices, heap order, membership and the minimum."""
    assert_equal(len(heap.entries), len(model_keys))
    var in_heap = List[Bool]()
    for _ in range(len(pos_of[])):
        in_heap.append(False)
    for idx in range(len(heap.entries)):
        var e = heap.entries[idx]
        assert_equal(pos_of[][Int(e.slot)], UInt32(idx))
        var m = model_index(model_keys, e.key)
        assert_true(m >= 0)
        assert_equal(model_slots[m], e.slot)
        if idx > 0:
            var parent = (idx - 1) // 2
            assert_false(e.key.lt(heap.entries[parent].key))
        in_heap[Int(e.slot)] = True
    for s in range(len(pos_of[])):
        if not in_heap[s]:
            assert_equal(pos_of[][s], NO_HEAP)
    if len(model_keys) == 0:
        assert_false(heap.peek_slot().__bool__())
        return
    var best = 0
    for i in range(1, len(model_keys)):
        if model_keys[i].lt(model_keys[best]):
            best = i
    assert_equal(heap.peek_slot().value(), model_slots[best])


def model_add(mut keys: List[LruKey], mut slots: List[UInt32], key: LruKey, slot: UInt32):
    keys.append(key)
    slots.append(slot)


def model_del(mut keys: List[LruKey], mut slots: List[UInt32], key: LruKey):
    var i = model_index(keys, key)
    _ = keys.pop(i)
    _ = slots.pop(i)


def test_indexed_min_heap_edge_cases_and_invariants() raises:
    """Port of upstream `indexed_min_heap_edge_cases_and_invariants` (residency/heap_tests.rs)."""
    var pos_of = new_pos_table()
    var heap = IndexedMinHeap()
    var mk = List[LruKey]()
    var ms = List[UInt32]()

    assert_false(heap.peek_slot().__bool__())
    assert_false(heap.pop(setter(pos_of)).__bool__())
    heap.remove(NO_HEAP, setter(pos_of))
    heap.remove(99, setter(pos_of))
    heap.update_key(NO_HEAP, LruKey(1, 1, 1), setter(pos_of))
    heap.update_key(99, LruKey(1, 1, 1), setter(pos_of))
    assert_equal(len(heap.entries), 0)

    var touches = List[UInt64]()
    for t in [30, 10, 20, 40]:
        touches.append(UInt64(t))
    for slot in range(4):
        var key = LruKey(touches[slot], UInt64(slot), 1)
        heap.push(key, UInt32(slot), setter(pos_of))
        model_add(mk, ms, key, UInt32(slot))
        assert_heap_invariants(heap, pos_of, mk, ms)

    # Equal-key update is a no-op; decrease and increase both keep heap order.
    heap.update_key(pos_of[][2], LruKey(20, 2, 1), setter(pos_of))
    assert_heap_invariants(heap, pos_of, mk, ms)

    model_del(mk, ms, LruKey(40, 3, 1))
    model_add(mk, ms, LruKey(5, 3, 1), 3)
    heap.update_key(pos_of[][3], LruKey(5, 3, 1), setter(pos_of))
    assert_heap_invariants(heap, pos_of, mk, ms)

    model_del(mk, ms, LruKey(5, 3, 1))
    model_add(mk, ms, LruKey(50, 3, 1), 3)
    heap.update_key(pos_of[][3], LruKey(50, 3, 1), setter(pos_of))
    assert_heap_invariants(heap, pos_of, mk, ms)

    # Removing a middle element and the last element keeps all back-indices valid.
    model_del(mk, ms, LruKey(20, 2, 1))
    heap.remove(pos_of[][2], setter(pos_of))
    assert_equal(pos_of[][2], NO_HEAP)
    assert_heap_invariants(heap, pos_of, mk, ms)

    var last = heap.entries[len(heap.entries) - 1]
    model_del(mk, ms, last.key)
    heap.remove(pos_of[][Int(last.slot)], setter(pos_of))
    assert_equal(pos_of[][Int(last.slot)], NO_HEAP)
    assert_heap_invariants(heap, pos_of, mk, ms)

    heap.clear()
    assert_equal(len(heap.entries), 0)


def test_indexed_min_heap_remove() raises:
    var pos_of = new_pos_table()
    var heap = IndexedMinHeap()
    for i in range(4):
        var f = Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)
        heap.push(LruKey(UInt64(10 - i), 0, 0), UInt32(i), f)
    var rm = Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)
    heap.remove(pos_of[][1], rm)
    assert_equal(len(heap.entries), 3)
    assert_equal(pos_of[][1], NO_HEAP)
    check_positions(heap, pos_of)
    # removing NO_HEAP is a no-op
    var noop = Fn2[UInt32, UInt32, NoneType, ArcPointer[List[UInt32]]](pos_of, record_pos)
    heap.remove(NO_HEAP, noop)
    assert_equal(len(heap.entries), 3)


def next_rand(mut state: UInt64) -> UInt64:
    """Rust `next_rand` of heap_tests.rs: xorshift64 step."""
    var x = state
    x = x ^ (x << 13)
    x = x ^ (x >> 7)
    x = x ^ (x << 17)
    state = x
    return x


def model_min(keys: List[LruKey], skip_mask: UInt64, use_skip: Bool, slots: List[UInt32]) -> Int:
    """Index of the least key in the model whose slot is not in `skip_mask` (-1 if none)."""
    var best = -1
    for i in range(len(keys)):
        if use_skip and (skip_mask & (UInt64(1) << UInt64(slots[i]))) != 0:
            continue
        if best < 0 or keys[i].lt(keys[best]):
            best = i
    return best


def test_indexed_min_heap_matches_model_under_random_ops_and_skips() raises:
    """Port of upstream `indexed_min_heap_matches_btreemap_under_random_ops_and_skips`
    (residency/heap_tests.rs). The Rust BTreeMap model is a linear list here; the op sequence,
    seed and invariant checks are the same."""
    var pos_of = ArcPointer[List[UInt32]](List[UInt32]())
    for _ in range(64):
        pos_of[].append(NO_HEAP)
    var heap = IndexedMinHeap()
    var has = List[Bool]()
    var slot_keys = List[LruKey]()
    for _ in range(64):
        has.append(False)
        slot_keys.append(LruKey(0, 0, 0))
    var mk = List[LruKey]()
    var ms = List[UInt32]()
    var seed = UInt64(0x9E3779B97F4A7C15)
    var clock = UInt64(1)

    for _ in range(5000):
        var op = next_rand(seed) % 10
        var slot_idx = Int(next_rand(seed) % 64)
        var slot = UInt32(slot_idx)
        if op < 3:
            clock += 1
            var key = LruKey(clock, UInt64(slot_idx), 7)
            if has[slot_idx]:
                var old = slot_keys[slot_idx]
                slot_keys[slot_idx] = key
                model_del(mk, ms, old)
                model_add(mk, ms, key, slot)
                heap.update_key(pos_of[][slot_idx], key, setter(pos_of))
            else:
                has[slot_idx] = True
                slot_keys[slot_idx] = key
                model_add(mk, ms, key, slot)
                heap.push(key, slot, setter(pos_of))
        elif op < 5:
            if has[slot_idx]:
                var touch = next_rand(seed) % (clock + 5)
                var key = LruKey(touch, UInt64(slot_idx), 7)
                var old = slot_keys[slot_idx]
                slot_keys[slot_idx] = key
                model_del(mk, ms, old)
                model_add(mk, ms, key, slot)
                heap.update_key(pos_of[][slot_idx], key, setter(pos_of))
        elif op < 7:
            if has[slot_idx]:
                var old = slot_keys[slot_idx]
                has[slot_idx] = False
                model_del(mk, ms, old)
                heap.remove(pos_of[][slot_idx], setter(pos_of))
                assert_equal(pos_of[][slot_idx], NO_HEAP)
        elif op < 9:
            var want = model_min(mk, UInt64(0), False, ms)
            var got = heap.pop(setter(pos_of))
            if want < 0:
                assert_false(got.__bool__())
            else:
                assert_true(got.__bool__())
                var e = got.value()
                assert_true(e.key == mk[want])
                assert_equal(e.slot, ms[want])
                has[Int(e.slot)] = False
                assert_equal(pos_of[][Int(e.slot)], NO_HEAP)
                model_del(mk, ms, e.key)
        else:
            var skip_mask = next_rand(seed)
            var want = model_min(mk, skip_mask, True, ms)
            var skipped_keys = List[LruKey]()
            var skipped_slots = List[UInt32]()
            var got_found = False
            var got_key = LruKey(0, 0, 0)
            var got_slot = UInt32(0)
            while True:
                var g = heap.pop(setter(pos_of))
                if not g:
                    break
                var e = g.value()
                if (skip_mask & (UInt64(1) << UInt64(e.slot))) != 0:
                    skipped_keys.append(e.key)
                    skipped_slots.append(e.slot)
                else:
                    got_found = True
                    got_key = e.key
                    got_slot = e.slot
                    break
            for i in range(len(skipped_keys)):
                heap.push(skipped_keys[i], skipped_slots[i], setter(pos_of))
            if want < 0:
                assert_false(got_found)
            else:
                assert_true(got_found)
                assert_true(got_key == mk[want])
                assert_equal(got_slot, ms[want])
                has[Int(got_slot)] = False
                model_del(mk, ms, got_key)
                assert_equal(pos_of[][Int(got_slot)], NO_HEAP)
        assert_heap_invariants(heap, pos_of, mk, ms)


struct FakeHeadControl(GpuHeadControlImpl):
    """CPU fake of a GPU head (mirrors rune-render-core's PinnedTestControl): counts calls in a
    shared cell and returns fixed results. No GPU call is made."""

    var calls: ArcPointer[List[Int]]
    var volatile_ok: Bool
    var purge_result: Bool

    def __init__(out self, volatile_ok: Bool, purge_result: Bool):
        var c = List[Int]()
        for _ in range(4):
            c.append(0)
        self.calls = ArcPointer[List[Int]](c^)
        self.volatile_ok = volatile_ok
        self.purge_result = purge_result

    def set_volatile(self) -> Bool:
        self.calls[][0] += 1
        return self.volatile_ok

    def make_non_volatile(self) -> Bool:
        self.calls[][1] += 1
        return self.volatile_ok

    def purge_empty_for_test(self) -> Bool:
        self.calls[][2] += 1
        return self.purge_result

    def release(self):
        self.calls[][3] += 1


def test_gpu_head_control_dispatches_to_impl() raises:
    var fake = FakeHeadControl(True, False)
    var calls = fake.calls.copy()
    var ctl = make_gpu_head_control(fake^)
    assert_true(ctl.set_volatile())
    assert_false(ctl.purge_empty_for_test())
    assert_true(ctl.make_non_volatile())
    ctl.release()
    assert_equal(calls[][0], 1)
    assert_equal(calls[][1], 1)
    assert_equal(calls[][2], 1)
    assert_equal(calls[][3], 1)


def test_gpu_head_control_copies_share_one_impl() raises:
    var fake = FakeHeadControl(False, True)
    var calls = fake.calls.copy()
    var ctl = make_gpu_head_control(fake^)
    var other = ctl.copy()
    assert_false(other.set_volatile())
    assert_true(ctl.purge_empty_for_test())
    assert_equal(calls[][0], 1)
    assert_equal(calls[][2], 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
