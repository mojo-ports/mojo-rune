# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/window/system_chrome.rs,
# runtime/rect.rs, runtime/layout_read.rs, runtime/node_pack.rs, runtime/text_selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for rune_el shared_types_86_5. Each behaviour is also checked against the Rust printer in
golden/shared_types_86_5 (diff 0).

Not ported (reasons in shared_types_86_5.mojo): Same, LayoutRead, note_read, Cursor, Shortcut,
SelectionChange, LazyVirtualSelection, SelectedText, TextSelection, RawPointerInput.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_core.key_code import KeyCode
from rune_core.keys import KeyPlatform, Mods
from rune_port_rt.dyn_fn import DynFn1, RcDynFn1
from rune_el.runtime.element_path_keys import (
    decode_key_segment,
    key_needs_escape,
    keyed_suffix_matches,
    segment_matches_key,
)
from rune_el.runtime.field_selection_keys import (
    FieldSelection,
    field_path_matches,
    field_selection_bounds_key,
)
from rune_el.shortcut_keys import key_table, us_char
from rune_el.el_el import ElAlign
from rune_el.shared_types_86_1 import Side
from rune_el.shared_types_86_5 import (
    AnchorPlacement,
    seen_field_selection_bounds_for,
    seen_placement,
    seen_rect,
    LayoutRects,
    LazyVirtualSelection,
    SHORTCUT_ALT,
    SHORTCUT_CTRL,
    SHORTCUT_SHIFT,
    SHORTCUT_SUPER,
    SelectedText,
    SelectionChange,
    Shortcut,
    TextSelection,
)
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
    TouchSelectionKind,
    TouchHandleAnchor,
    TouchSelectionSnapshot,
    Same,
    LayoutReads,
    note_read,
    ShortcutError,
    ShortcutErrorKind,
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


def test_touch_selection_snapshot_fields() raises:
    var caret = TouchSelectionSnapshot(
        TouchSelectionKind.FieldCaret,
        TouchHandleAnchor(10.0, 1.0, 2.0, True),
        None,
        F4(0.0, 0.0, 100.0, 50.0),
        True,
        False,
        True,
        7,
    )
    assert_true(caret.end is None)
    assert_equal(caret.revision, 7)
    assert_false(TouchHandleAnchor.hidden().visible)
    assert_true(caret == caret)


def _check_parse(input: String, expected: String) raises:
    var s = Shortcut.parse_on(input, KeyPlatform.Mac)
    assert_true(s.__bool__())
    assert_equal(s.value().to_text(), expected)
    var again = Shortcut.parse_on(expected, KeyPlatform.Mac)
    assert_true(again.__bool__())
    assert_true(again.value() == s.value())


def _check_reject(input: String) raises:
    assert_false(Shortcut.parse_on(input, KeyPlatform.Mac).__bool__())


def test_shortcut_canonical_aliases() raises:
    _check_parse("CMD+Shift+Space", "shift+super+space")
    _check_parse("OPTION+Control+Return", "ctrl+alt+enter")
    _check_parse("super+SHIFT+ctrl+ALT+F24", "ctrl+alt+shift+super+f24")
    _check_parse(" ctrl + A ", "ctrl+a")
    _check_parse("esc", "escape")
    _check_parse("cmd+/", "super+slash")
    _check_parse("KeyK", "k")
    _check_parse("Digit7", "7")
    _check_parse("BracketLeft", "bracketleft")
    _check_parse("Semicolon", "semicolon")
    _check_parse("printscreen", "printscreen")
    _check_parse("PrintScreen", "printscreen")
    _check_parse("print", "printscreen")
    _check_parse("PRINT", "printscreen")
    _check_parse("prtsc", "printscreen")
    _check_parse("PrtSc", "printscreen")
    _check_parse("ctrl+printscreen", "ctrl+printscreen")
    _check_parse("alt+print", "alt+printscreen")
    _check_parse("shift+prtsc", "shift+printscreen")
    _check_parse("super+printscreen", "super+printscreen")
    _check_parse("plus", "equal")
    _check_parse("numpadenter", "enter")


def test_shortcut_rejects_ambiguous_and_incomplete() raises:
    for input in [
        "", "cmd", "cmd+", "cmd++a", "cmd+super+a", "a+b", "a+shift", "ctrl+unknown",
        "F0", "f25", "f01", "é", "hyper+a",
    ]:
        _check_reject(String(input))


def test_shortcut_mod_resolves_per_platform() raises:
    var mac = Shortcut.parse_on("mod+s", KeyPlatform.Mac)
    assert_equal(mac.value().mods, SHORTCUT_SUPER)
    var linux = Shortcut.parse_on("mod+s", KeyPlatform.Linux)
    assert_equal(linux.value().mods, SHORTCUT_CTRL)
    # `mod` has its own name bit, so `mod+ctrl` is accepted and both resolve to Ctrl off macOS.
    var both = Shortcut.parse_on("mod+ctrl+s", KeyPlatform.Linux)
    assert_true(both.__bool__())
    assert_equal(both.value().mods, SHORTCUT_CTRL)
    assert_false(Shortcut.parse_on("ctrl+ctrl+s", KeyPlatform.Linux).__bool__())


def test_shortcut_physical_round_trip_every_key() raises:
    for entry in key_table():
        var mods = Mods()
        mods.ctrl = True
        mods.shift = True
        var sc = Shortcut.from_physical_key_on(entry[0], mods, KeyPlatform.Mac)
        assert_true(sc.__bool__())
        var back = Shortcut.parse_on(sc.value().to_text(), KeyPlatform.Mac)
        assert_true(back.__bool__())
        assert_true(back.value().physical_key() == entry[0])


def test_shortcut_from_physical_key_rules() raises:
    assert_false(Shortcut.from_physical_key_on(KeyCode.ShiftLeft, Mods(), KeyPlatform.Mac).__bool__())
    var bare = Shortcut.from_physical_key_on(KeyCode.PrintScreen, Mods(), KeyPlatform.Mac)
    assert_equal(bare.value().to_text(), "printscreen")
    assert_true(bare.value().require_modifier())
    var shifted_mods = Mods()
    shifted_mods.shift = True
    var shifted = Shortcut.from_physical_key_on(KeyCode.PrintScreen, shifted_mods, KeyPlatform.Mac)
    assert_equal(shifted.value().to_text(), "shift+printscreen")
    assert_true(shifted.value().require_modifier())
    assert_false(Shortcut.parse_on("space", KeyPlatform.Mac).value().require_modifier())
    assert_false(Shortcut.parse_on("shift+a", KeyPlatform.Mac).value().require_modifier())
    assert_true(Shortcut.parse_on("f5", KeyPlatform.Mac).value().require_modifier())


def test_shortcut_cmd_flag_per_platform() raises:
    var cmd_mods = Mods()
    cmd_mods.cmd = True
    var on_mac = Shortcut.from_physical_key_on(KeyCode.KeyA, cmd_mods, KeyPlatform.Mac)
    assert_equal(on_mac.value().to_text(), "super+a")
    var on_linux = Shortcut.from_physical_key_on(KeyCode.KeyA, cmd_mods, KeyPlatform.Linux)
    assert_equal(on_linux.value().to_text(), "ctrl+a")
    var m = on_mac.value().modifiers_on(KeyPlatform.Mac)
    assert_true(m.cmd and m.logo and not m.ctrl)
    assert_equal(on_mac.value().mods & SHORTCUT_ALT, 0)
    assert_equal(on_mac.value().mods & SHORTCUT_SHIFT, 0)


def test_shortcut_us_char() raises:
    assert_equal(us_char(KeyCode.Minus).value(), "-")
    assert_equal(us_char(KeyCode.KeyA).value(), "a")
    assert_equal(us_char(KeyCode.Digit7).value(), "7")
    assert_false(us_char(KeyCode.F1).__bool__())
    assert_false(us_char(KeyCode.Space).__bool__())


def test_element_path_key_segments() raises:
    assert_true(key_needs_escape(""))
    assert_true(key_needs_escape("a/b"))
    assert_true(key_needs_escape("#0"))
    assert_true(key_needs_escape("#!x"))
    assert_false(key_needs_escape("plain"))
    assert_false(decode_key_segment("#2").__bool__())
    assert_false(decode_key_segment("#p3").__bool__())
    assert_equal(decode_key_segment("plain").value(), "plain")
    assert_equal(decode_key_segment("#!a%2Fb").value(), "a/b")
    assert_equal(decode_key_segment("#!a%25b").value(), "a%b")
    # A `%` with fewer than two bytes after it is left as written (upstream `i + 2 < len`).
    assert_equal(decode_key_segment("#!a%2").value(), "a%2")
    assert_true(segment_matches_key("#!a%2Fb", "a/b"))
    assert_false(segment_matches_key("a/b", "a/b"))


def test_element_path_keyed_suffix() raises:
    assert_true(keyed_suffix_matches("form/#2/slider/#0/knob", "slider/knob"))
    assert_true(keyed_suffix_matches("#0/rows/#!row%2F0/field", "row/0/field"))
    assert_false(keyed_suffix_matches("a/b", "x/b"))
    assert_false(keyed_suffix_matches("a/b", ""))


def test_field_path_matches() raises:
    assert_true(field_path_matches("composer/input", "input"))
    assert_true(field_path_matches("composer/input", "composer/input"))
    assert_true(field_path_matches("form/#2/slider/#0/knob", "slider/knob"))
    assert_false(field_path_matches("composer/input", "comp"))
    assert_false(field_path_matches("composer/input", ""))


def test_field_selection_boxes_for_key() raises:
    var boxes = List[F4]()
    boxes.append(F4(1.0, 2.0, 3.0, 4.0))
    var sel = FieldSelection.some("composer/input", boxes^)
    var hit = sel.boxes_for("input")
    assert_equal(len(hit), 1)
    assert_equal(hit[0][2], 3.0)
    assert_equal(len(sel.boxes_for("other")), 0)
    var none = FieldSelection()
    assert_equal(len(none.boxes_for("input")), 0)
    assert_true(none == FieldSelection())


def test_layout_rects_defaults_and_maps() raises:
    var rects = LayoutRects()
    assert_equal(len(rects.rects), 0)
    assert_equal(len(rects.selection), 0)
    assert_false(rects.field_selection.present)
    assert_false(rects.touch_selection.__bool__())
    rects.rects["save"] = Optional[F4](F4(0.0, 0.0, 10.0, 5.0))
    assert_true("save" in rects.rects)
    assert_equal(rects.rects["save"].value()[2], 10.0)
    rects.rects["gone"] = Optional[F4](None)
    assert_true("gone" in rects.rects)
    assert_false(rects.rects["gone"].__bool__())


def test_encode_user_key_escapes_field_selection_bounds_keys() raises:
    var k = field_selection_bounds_key("composer")
    assert_equal(encode_user_key(k), "\x01literal:" + k)
    assert_equal(encode_user_key("plain"), "plain")


def test_seen_rect_and_placement() raises:
    var rects = LayoutRects()
    rects.rects["save"] = Optional[F4](F4(1.0, 2.0, 3.0, 4.0))
    rects.rects["gone"] = Optional[F4](None)
    var bk = field_selection_bounds_key("composer/input")
    rects.rects[bk] = Optional[F4](F4(5.0, 6.0, 7.0, 8.0))
    assert_equal(seen_rect(rects, "save").value()[2], 3.0)
    assert_false(seen_rect(rects, "gone").__bool__())
    assert_false(seen_rect(rects, "missing").__bool__())
    assert_equal(seen_rect(rects, field_selection_bounds_key("composer/input")).value()[0], 5.0)
    assert_equal(seen_rect(rects, field_selection_bounds_key("input")).value()[0], 5.0)
    assert_false(seen_rect(rects, field_selection_bounds_key("other")).__bool__())
    assert_true(seen_field_selection_bounds_for(rects, "composer").__bool__())
    rects.placements["a"] = Optional[AnchorPlacement](AnchorPlacement(Side.Bottom, ElAlign.End))
    rects.placements["b"] = Optional[AnchorPlacement](None)
    assert_true(seen_placement(rects, "a").value().side == Side.Bottom)
    assert_false(seen_placement(rects, "b").__bool__())
    assert_false(seen_placement(rects, "c").__bool__())


def _join(r: VirtualDocumentCopyRange) -> Optional[String]:
    return Optional[String](r.start.row_key + "-" + r.end.row_key)


def _decline(r: VirtualDocumentCopyRange) -> Optional[String]:
    return None


def _one(var t: SelectedText) -> List[SelectedText]:
    var out = List[SelectedText]()
    out.append(t^)
    return out^


def _range(backward: Bool) -> VirtualDocumentCopyRange:
    var start = VirtualDocumentEndpoint(0, "r0", "", 0)
    var end = VirtualDocumentEndpoint(3, "r3", "", 2)
    return VirtualDocumentCopyRange(1, start^, end^, backward, "list")


def _text_sel(text: String) -> TextSelection:
    var st = SelectedText("p", Optional[String](None), 0, 1, 1, True, text, text)
    return TextSelection(_one(st^), text, False, False)


def test_selection_change_direct_started_and_cleared() raises:
    var fresh = SelectionChange(Optional[TextSelection](_text_sel("hi")), Optional[LazyVirtualSelection](None), False, False)
    assert_true(fresh.started())
    assert_false(fresh.cleared())
    assert_equal(fresh.selection().value().text, "hi")
    assert_false(fresh.virtual_document_selection().__bool__())
    var gone = SelectionChange(Optional[TextSelection](None), Optional[LazyVirtualSelection](None), True, False)
    assert_true(gone.cleared())
    assert_false(gone.started())
    assert_false(gone.selection().__bool__())


def test_selection_change_lazy_range_only() raises:
    var lazy = LazyVirtualSelection.range_only(_range(False))
    assert_false(lazy.has_provider())
    var change = SelectionChange(Optional[TextSelection](None), Optional[LazyVirtualSelection](lazy^), False, True)
    assert_true(change.started())
    assert_true(change.dragging())
    # No provider and no fallback: the whole selection is not materialized.
    assert_false(change.selection().__bool__())
    assert_equal(change.virtual_document_selection().value().end.row_index, 3)


def test_selection_change_lazy_provider_materializes() raises:
    var provider = RcDynFn1[VirtualDocumentCopyRange, Optional[String]](
        DynFn1[VirtualDocumentCopyRange, Optional[String]](_join)
    )
    var lazy = LazyVirtualSelection.with_provider(_range(True), provider^, List[SelectedText](), False)
    assert_true(lazy.has_provider())
    var change = SelectionChange(Optional[TextSelection](None), Optional[LazyVirtualSelection](lazy^), True, False)
    var sel = change.selection().value().copy()
    assert_equal(sel.text, "r0-r3")
    assert_true(sel.backward)
    assert_false(sel.truncated)
    assert_true(change.virtual_document_selection().value().backward)
    assert_true(change.cleared() == False)


def test_selection_change_declined_provider_uses_endpoints() raises:
    var provider = RcDynFn1[VirtualDocumentCopyRange, Optional[String]](
        DynFn1[VirtualDocumentCopyRange, Optional[String]](_decline)
    )
    var endpoints = List[SelectedText]()
    endpoints.append(SelectedText("a", Optional[String](None), 0, 1, 1, True, "a", "a"))
    endpoints.append(SelectedText("b", Optional[String](None), 0, 1, 1, True, "b", "b"))
    var lazy = LazyVirtualSelection.with_provider(_range(False), provider^, endpoints^, True)
    var sel = lazy.text_selection().value().copy()
    assert_equal(sel.text, "a\nb")
    assert_true(sel.truncated)
    assert_equal(len(sel.texts), 2)
    assert_false(lazy.try_provider_selection().__bool__())


def test_selection_change_equality() raises:
    var a = SelectionChange(Optional[TextSelection](_text_sel("x")), Optional[LazyVirtualSelection](None), False, False)
    var b = SelectionChange(Optional[TextSelection](_text_sel("x")), Optional[LazyVirtualSelection](None), False, False)
    assert_true(a.equals(b))
    var c = SelectionChange(Optional[TextSelection](_text_sel("x")), Optional[LazyVirtualSelection](None), False, True)
    assert_false(a.equals(c))
    var d = SelectionChange(Optional[TextSelection](_text_sel("y")), Optional[LazyVirtualSelection](None), False, False)
    assert_false(a.equals(d))


def _width(r: F4) -> Float32:
    return r[2]


def test_same_holds_and_moved() raises:
    var same = Same.new[Float32](DynFn1[F4, Float32](_width), 1)
    assert_true(same.holds(F4(0.0, 0.0, 10.0, 1.0), F4(5.0, 0.0, 10.0, 9.0)))
    assert_false(same.holds(F4(0.0, 0.0, 10.0, 1.0), F4(0.0, 0.0, 11.0, 1.0)))
    assert_false(same.moved_by(Optional[F4](F4(0, 0, 10, 1)), Optional[F4](F4(3, 3, 10, 9))))
    assert_true(same.moved_by(Optional[F4](F4(0, 0, 10, 1)), Optional[F4](F4(0, 0, 11, 1))))
    assert_true(same.moved_by(Optional[F4](F4(0, 0, 10, 1)), Optional[F4](None)))
    assert_false(same.moved_by(Optional[F4](None), Optional[F4](None)))


def test_same_identity_survives_copy() raises:
    var a = Same.new[Float32](DynFn1[F4, Float32](_width), 7)
    var b = a.copy()
    assert_true(a.is_same_fn(b))
    var c = Same.new[Float32](DynFn1[F4, Float32](_width), 8)
    assert_false(a.is_same_fn(c))


def test_layout_reads_dedupe_per_kind() raises:
    var reads = LayoutReads()
    note_read(reads, "save", Optional[Same](None))
    note_read(reads, "save", Optional[Same](None))
    assert_equal(len(reads), 1)
    note_read(reads, "save", Optional[Same](Same.new[Float32](DynFn1[F4, Float32](_width), 1)))
    assert_equal(len(reads), 2)
    note_read(reads, "save", Optional[Same](Same.new[Float32](DynFn1[F4, Float32](_width), 1)))
    assert_equal(len(reads), 2)
    assert_true(reads[0].moved_by(Optional[F4](F4(0, 0, 1, 1)), Optional[F4](F4(0, 0, 9, 1))))
    assert_false(reads[1].moved_by(Optional[F4](F4(0, 0, 1, 1)), Optional[F4](F4(0.25, 0, 1, 1))))


def test_shortcut_error_display() raises:
    var bad = Shortcut.parse_error_on("cmd+unknown", KeyPlatform.Mac)
    assert_true(bad.__bool__())
    assert_equal(bad.value().display(), "invalid accelerator: cmd+unknown")
    assert_false(Shortcut.parse_error_on("cmd+s", KeyPlatform.Mac).__bool__())
    var backend = ShortcutError(ShortcutErrorKind.Backend, "portal")
    assert_equal(backend.display(), "shortcut backend: portal")
    assert_equal(ShortcutError(ShortcutErrorKind.Conflict, "").display(), "shortcut is already registered")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
