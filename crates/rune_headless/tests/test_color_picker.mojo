# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/color_picker_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED (part 133.2): runtime_headless_color_picker_plane_hue_alpha_swatches_and_cancel needs the El/Runtime port and ColorPicker wiring.
from std.math import abs, nan
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.keys import Key, KeyEvent, Mods
from rune_edit.single_line import TextEdit
from rune_headless.color_picker.hsv import Hsv, Hsva, pack_sv, unpack_sv
from rune_headless.color_picker.mod import (
    ColorFormat,
    ColorPickerLabel,
    HexDraft,
    HexEvent,
    default_label,
    resolve_label,
    step_alpha_key,
    step_hex,
    step_plane_key,
    sync_hex,
)


def _hex2(v: Int) -> String:
    var digits = "0123456789abcdef"
    var hi = v // 16
    var lo = v % 16
    return String(digits[byte=hi]) + String(digits[byte=lo])


def _code(r: Int, g: Int, b: Int) -> String:
    return "#" + _hex2(r) + _hex2(g) + _hex2(b)


def key_ev(var key: Key, shift: Bool) -> KeyEvent:
    var m = Mods()
    m.shift = shift
    return KeyEvent(key^, m)


def near(a: Float32, b: Float32, tol: Float32) -> Bool:
    return abs(a - b) < tol


def test_hsv_and_hsva_conversions_and_hex_round_trips() raises:
    for r in range(0, 256, 17):
        for g in range(0, 256, 17):
            for b in range(0, 256, 17):
                var hsv = Hsv.from_srgb8(UInt8(r), UInt8(g), UInt8(b))
                var back = hsv.to_srgb8()
                assert_true(back.r == UInt8(r) and back.g == UInt8(g) and back.b == UInt8(b))
                var code = _code(r, g, b)
                assert_equal(Hsv.from_hex(code).value().hex(), code)
                assert_equal(Hsv.from_color(hsv.to_color()).hex(), code)

                var hsva = Hsva.from_srgba8(UInt8(r), UInt8(g), UInt8(b), 0x80)
                var ba = hsva.to_srgba8()
                assert_true(ba.r == UInt8(r) and ba.g == UInt8(g) and ba.b == UInt8(b) and ba.a == 0x80)
                var code_a = code + "80"
                assert_equal(Hsva.from_hex(code_a).value().hex(), code_a)
                assert_equal(Hsva.from_color(hsva.to_color()).hex(), code_a)

    # Hsv strictly rejects alpha hex; Hsva accepts #rgb, #rgba, #rrggbb, #rrggbbaa.
    assert_false(Bool(Hsv.from_hex("#3366ff80")))
    assert_false(Bool(Hsv.from_hex("#f80c")))
    assert_equal(Hsva.from_hex(" #F80 ").value().hex(), "#ff8800ff")
    assert_equal(Hsva.from_hex("#f80c").value().hex(), "#ff8800cc")
    assert_equal(Hsva.from_hex("3366FF40").value().hex(), "#3366ff40")
    assert_equal(Hsva.from_hex("#3366ff40").value().hex_rgb(), "#3366ff")
    assert_false(Bool(Hsva.from_hex("#12345")))
    assert_equal(Hsva().a, 1.0)

    # NaN & keep_hue
    assert_true(Hsv.new(nan[DType.float32](), nan[DType.float32](), 2.0) == Hsv(0.0, 0.0, 1.0))
    var teal = Hsva.new(180.0, 0.6, 0.7, 0.4)
    var gray = Hsva.from_hex("#80808080").value().keep_hue(teal)
    assert_equal(gray.h, 180.0)
    assert_true(near(gray.a, 128.0 / 255.0, 1e-4))
    var black = Hsv.from_hex("#000").value().keep_hue(teal.hsv())
    assert_true(black.h == 180.0 and black.s == 0.6 and black.v == 0.0)
    assert_equal(Hsv.from_hex("#ff0000").value().to_color().a, 1.0)


def test_pack_sv_labels_and_hex_draft_state_machine() raises:
    var ss: List[Float32] = [0.0, 0.25, 0.5, 0.73, 1.0]
    var vs: List[Float32] = [0.0, 0.1, 0.5, 0.89, 1.0]
    for s in ss:
        for v in vs:
            var u = unpack_sv(pack_sv(s, v))
            assert_true(abs(u[0] - s) <= 1.0 / 4095.0 + 1e-6)
            assert_true(abs(u[1] - v) <= 1.0 / 4095.0 + 1e-6)

    assert_true(ColorFormat.Hex.toggle() == ColorFormat.Rgb)
    assert_true(ColorFormat.Rgb.toggle() == ColorFormat.Hex)
    assert_equal(default_label(ColorPickerLabel.Alpha()), "Alpha")
    assert_equal(default_label(ColorPickerLabel.AlphaValue(75)), "75%")

    # A custom label closure, as its results: Hue -> "Teinte", Alpha -> blank (falls back).
    assert_equal(resolve_label(Optional[String]("Teinte"), ColorPickerLabel.Hue()), "Teinte")
    assert_equal(resolve_label(Optional[String]("   "), ColorPickerLabel.Alpha()), "Alpha")
    assert_equal(resolve_label(Optional[String](), ColorPickerLabel.Hue()), "Hue")

    var draft = HexDraft.Synced
    assert_true(step_hex(draft, HexEvent.CommitAsked, False).is_empty())
    assert_false(step_hex(draft, HexEvent.CommitAsked, True).is_empty())
    assert_true(step_hex(draft, HexEvent.Edited).is_empty())
    assert_true(draft == HexDraft.Editing)
    assert_false(step_hex(draft, HexEvent.CommitAsked, False).is_empty())
    assert_true(step_hex(draft, HexEvent.Settled).is_empty())
    assert_true(draft == HexDraft.Synced)

    var edit = TextEdit("#f80")
    sync_hex(edit, Hsv.from_hex("#ff8800").value())
    assert_equal(edit.text, "#f80")  # equivalent shorthand preserved
    sync_hex(edit, Hsv.from_hex("#00ff00").value())
    assert_equal(edit.text, "#00ff00")


def test_pure_keyboard_step_math_for_plane_and_alpha() raises:
    var base = Hsv.new(200.0, 0.5, 0.5)
    assert_true(near(step_plane_key(key_ev(Key.Right(), False), base).value().s, 0.51, 1e-6))
    assert_true(near(step_plane_key(key_ev(Key.Left(), True), base).value().s, 0.4, 1e-6))
    assert_true(near(step_plane_key(key_ev(Key.Up(), False), base).value().v, 0.51, 1e-6))
    assert_true(near(step_plane_key(key_ev(Key.PageDown(), False), base).value().v, 0.4, 1e-6))
    var ctrl = Mods()
    ctrl.ctrl = True
    assert_false(Bool(step_plane_key(KeyEvent(Key.Right(), ctrl), base)))

    assert_true(near(step_alpha_key(key_ev(Key.Right(), False), 0.5).value(), 0.51, 1e-6))
    assert_true(near(step_alpha_key(key_ev(Key.Down(), True), 0.5).value(), 0.4, 1e-6))
    assert_equal(step_alpha_key(key_ev(Key.Home(), False), 0.5).value(), 0.0)
    assert_equal(step_alpha_key(key_ev(Key.End(), False), 0.5).value(), 1.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
