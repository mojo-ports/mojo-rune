# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/window/system_chrome.rs,
# runtime/rect.rs, runtime/layout_read.rs, runtime/node_pack.rs, runtime/text_selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for rune_el shared_types_86_5. Each behaviour is also checked against the Rust printer in
golden/shared_types_86_5 (diff 0).

Not ported (reasons in shared_types_86_5.mojo): Same, LayoutRead, note_read, Cursor, Shortcut,
SelectionChange, LazyVirtualSelection, SelectedText, TextSelection, RawPointerInput.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_el.shared_types_86_5 import (
    Orientations,
    ORIENT_ALL,
    ORIENT_LANDSCAPE_LEFT,
    ORIENT_PORTRAIT,
    ScreenEdges,
    StatusBarStyle,
    SystemChrome,
    WideColorBlend,
    WideColorDepth,
    ResizeEdge,
    NodeKey,
    VirtualDocumentEndpoint,
    VirtualDocumentCopyRange,
    F4,
    intersect,
    window_key,
    anchor_key,
    scoped_key,
    encode_user_key,
    decode_user_key,
    size,
    moved,
    orientations_default,
)


def test_orientations_flags() raises:
    var all = orientations_default()
    assert_equal(all.bits, ORIENT_ALL)
    var landscape = Orientations.from_bits_truncate(ORIENT_LANDSCAPE_LEFT | 0x80)
    assert_equal(landscape.bits, ORIENT_LANDSCAPE_LEFT)
    assert_true(all.contains(landscape))
    assert_false(landscape.contains(all))
    assert_true(landscape.intersects(Orientations(ORIENT_LANDSCAPE_LEFT | ORIENT_PORTRAIT)))
    assert_true(Orientations(0).is_empty())
    assert_equal(all.without(landscape).bits, ORIENT_ALL & ~ORIENT_LANDSCAPE_LEFT)


def test_screen_edges_flags() raises:
    var edges = ScreenEdges.from_bits_truncate(0xFF)
    assert_equal(edges.bits, 15)
    assert_true(edges.contains(ScreenEdges(4)))
    assert_equal(edges.without(ScreenEdges(1)).bits, 14)


def test_system_chrome_default_and_packed_zero() raises:
    var chrome = SystemChrome.new()
    assert_false(Bool(chrome.orientations))
    assert_equal(chrome.to_packed_u16(), 0)
    assert_true(SystemChrome.from_packed_u16(0) == chrome)


def test_system_chrome_packed_round_trip() raises:
    var chrome = SystemChrome(
        Optional[Orientations](Orientations(ORIENT_PORTRAIT | ORIENT_LANDSCAPE_LEFT)),
        True,
        StatusBarStyle.Dark,
        True,
        ScreenEdges(ScreenEdges(9).bits),
    )
    var raw = chrome.to_packed_u16()
    assert_true(SystemChrome.from_packed_u16(raw) == chrome)
    assert_equal(raw, UInt16(5 | 16 | 32 | (2 << 6) | (1 << 8) | (9 << 9)))


def test_system_chrome_diff() raises:
    var a = SystemChrome.new()
    var b = a
    assert_false(a.diff(b).any())
    b.status_bar_style = StatusBarStyle.Light
    var d = a.diff(b)
    assert_true(d.status_bar)
    assert_false(d.orientations)
    b.orientations = Optional[Orientations](Orientations(ORIENT_ALL))
    assert_true(a.diff(b).orientations)
    var c = b
    c.orientations = Optional[Orientations](Orientations(ORIENT_PORTRAIT))
    assert_true(b.diff(c).orientations)


def test_wide_color_enums() raises:
    assert_true(WideColorBlend.Linear != WideColorBlend.Srgb)
    assert_true(WideColorDepth.Float16 != WideColorDepth.Compact)


def test_resize_edge_variants() raises:
    assert_true(ResizeEdge.North != ResizeEdge.SouthEast)
    assert_true(ResizeEdge.NorthWest == ResizeEdge.NorthWest)


def test_intersect_clips_boxes() raises:
    var r = intersect(F4(0.0, 0.0, 10.0, 10.0), F4(5.0, -2.0, 20.0, 6.0))
    assert_equal(r[0], 5.0)
    assert_equal(r[1], 0.0)
    assert_equal(r[2], 10.0)
    assert_equal(r[3], 6.0)


def test_key_helpers() raises:
    assert_equal(window_key("save"), "\x01window:save")
    assert_equal(anchor_key("save"), "\x01anchor:save")
    assert_equal(scoped_key("panel", "btn"), "\x01scope:panel\x02btn")
    assert_equal(encode_user_key("plain"), "plain")
    assert_equal(encode_user_key("\x01literal:x"), "\x01literal:\x01literal:x")
    assert_equal(decode_user_key("\x01literal:x"), "x")
    assert_equal(decode_user_key("plain"), "plain")


def test_size_and_moved() raises:
    var s = size(F4(1.0, 2.0, 30.0, 40.0))
    assert_equal(s[0], 30.0)
    assert_equal(s[1], 40.0)
    assert_false(moved(Optional[F4](F4(0, 0, 1, 1)), Optional[F4](F4(0.25, 0, 1, 1))))
    assert_true(moved(Optional[F4](F4(0, 0, 1, 1)), Optional[F4](F4(0.75, 0, 1, 1))))
    assert_true(moved(Optional[F4](F4(0, 0, 1, 1)), Optional[F4](None)))
    assert_false(moved(Optional[F4](None), Optional[F4](None)))


def test_node_key() raises:
    var none = NodeKey.none()
    assert_true(none.is_none())
    assert_false(none.is_some())
    var k = NodeKey.from_str("row-1")
    assert_equal(k.as_deref().value(), "row-1")
    assert_true(k == NodeKey.from_str("row-1"))
    assert_false(k == none)


def test_virtual_document_copy_range_anchor_focus() raises:
    var start = VirtualDocumentEndpoint(2, "a", "", 3)
    var end = VirtualDocumentEndpoint(7, "b", "t", 9)
    var fwd = VirtualDocumentCopyRange(1, start.copy(), end.copy(), False, "list")
    assert_equal(fwd.anchor().row_index, 2)
    assert_equal(fwd.focus().row_index, 7)
    var back = VirtualDocumentCopyRange(1, start.copy(), end.copy(), True, "list")
    assert_equal(back.anchor().row_index, 7)
    assert_equal(back.focus().byte_offset, 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
