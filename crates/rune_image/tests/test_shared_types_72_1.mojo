# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/slots.rs and
# crates/rune-image/src/residency/heap.rs. Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared-types check for part 72.1, first slice (LruKey, NO_HEAP, SlotKey, SlotExposure).

The sweep replays the scratch Rust printer (a verbatim copy of `SlotExposure` and of the tuple
ordering of `LruKey`). The printer writes 772 lines; the test rebuilds the same lines and checks
their count and FNV-1a 64 hash against the printer's output. Equal hashes mean identical text.

Not ported in 72.1 (reasons; the markers are also at the end of shared_types_72_1.mojo):
- closure-based (`impl FnMut` arguments): IndexedMinHeap, HeadArena, Slots::retain,
  Slots::move_slot/insert/remove, dispatch_gpu_upload, svg_rgba_with_size*, rasterize_in_browser.
- Arc/Weak-based: AnimTrack, PendingData::StreamFrame, SvgRasterOptions, DefaultSvgFonts,
  GpuUploadPayload, GpuPinSet.
- need later parts: Slot and Slots struct (FrameInner, ImagePage), PendingData::Frame,
  TailPageMeta, PendingWrite, can_retain_undrawn_head, migrate_scope, decode_input_web,
  from_url items, set_default_svg_fonts and the other svg_* functions.
Upstream tests: none are listed for 72.1 in the plan, so no upstream test is ported here.
"""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.shared_types_72_1 import LruKey, NO_HEAP, SlotExposure, SlotKey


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


def test_sweep_matches_rust_printer() raises:
    var text = sweep_text()
    var lines = 0
    for b in text.as_bytes():
        if b == UInt8(10):
            lines += 1
    assert_equal(lines, 772)
    assert_equal(String(fnv1a(text)), String(UInt64(0xEBB3C1D3C83ADFD4)))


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
