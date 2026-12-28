# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels/gamut_tests.rs (pure parts)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the pure parts of `pixels/gamut_tests.rs`: default sRGB gamut, gamut tagging through `set_gamut`,
`replace_gamut` (previous bytes returned, malformed length keeps the frame and gamut, clearing resets to
sRGB), the Display P3 straight-alpha conversion through `straight_rgba_for_gamut` and `to_rgba`, the BT.2020
conversion, and `update_rects` keeping Display P3.

Not ported: the atlas placement, wake/subscribe, `Arc` pointer identity, `with_rgba`, `with_copy_pixels`
(`Cow` borrow vs owned), `Held` and the copy-on-write slow paths. Those need the runtime atlas, live
sources and `Arc` sharing (steps 72/73 runtime, and the Rust-only shared buffers).
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_image.lib import ColorGamut
from rune_image.mips.convert import straight_rgba_for_gamut
from rune_image.pixels.mod import (
    Pixels,
    pixels_from_rgba,
    pixels_from_rgba_gamut,
    set_gamut,
    replace_gamut,
    replace,
    update_rects,
    to_rgba,
)
from rune_image.pixels.dirty import Rect


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("gamut check failed: " + msg)


def same(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_default_methods_report_srgb_gamut() raises:
    var empty = Pixels()
    check(empty.gamut == ColorGamut.Srgb, "empty pixels report sRGB")

    var from_vec = pixels_from_rgba(1, 1, [255, 0, 0, 255])
    check(from_vec.gamut == ColorGamut.Srgb, "from_rgba reports sRGB")

    var px = Pixels()
    set_gamut(px, 1, 1, [255, 0, 0, 255], ColorGamut.Srgb)
    check(px.gamut == ColorGamut.Srgb, "set_gamut sRGB")

    var old = replace(px, 1, 1, [0, 0, 255, 255])
    check(len(old) == 4, "replace returns previous frame")
    check(px.gamut == ColorGamut.Srgb, "replace keeps sRGB")


def test_set_gamut_tags_pixels_and_malformed_lengths_keep_the_frame() raises:
    var px = Pixels()
    set_gamut(px, 2, 1, [255, 0, 0, 255, 200, 120, 60, 255], ColorGamut.DisplayP3)
    check(px.gamut == ColorGamut.DisplayP3, "set_gamut tags Display P3")
    check(px.width == 2 and px.height == 1, "size after set_gamut")

    # Malformed lengths do not displace the existing frame or gamut.
    var before = px.data.copy()
    set_gamut(px, 2, 1, [0, 0, 0, 0], ColorGamut.Srgb)
    check(px.gamut == ColorGamut.DisplayP3, "malformed set_gamut keeps Display P3")
    check(same(px.data, before), "malformed set_gamut keeps bytes")

    # Clearing to empty resets gamut to Srgb.
    var none = List[UInt8]()
    set_gamut(px, 0, 0, none^, ColorGamut.DisplayP3)
    check(px.width == 0 and px.height == 0, "cleared size")
    check(px.gamut == ColorGamut.Srgb, "cleared gamut resets to sRGB")


def test_replace_gamut_returns_previous_frame_and_resets_on_clear() raises:
    var px = Pixels()

    # Initial sRGB frame.
    var first = replace_gamut(px, 2, 1, [255, 0, 0, 255, 0, 0, 0, 255], ColorGamut.Srgb)
    check(len(first) == 0, "first replace returns empty")
    check(px.gamut == ColorGamut.Srgb, "first replace is sRGB")

    # Switch to Display P3: returns the previous frame and flips the gamut.
    var recycled = replace_gamut(px, 2, 1, [255, 0, 0, 255, 200, 120, 60, 255], ColorGamut.DisplayP3)
    check(same(recycled, [255, 0, 0, 255, 0, 0, 0, 255]), "recycled previous frame")
    check(px.gamut == ColorGamut.DisplayP3, "gamut flips to Display P3")

    # Switching back via default replace resets gamut to Srgb.
    var recycled_p3 = replace(px, 2, 1, recycled^)
    check(same(recycled_p3, [255, 0, 0, 255, 200, 120, 60, 255]), "replace returns P3 frame")
    check(px.gamut == ColorGamut.Srgb, "default replace resets to sRGB")

    # Malformed replace_gamut preserves frame and gamut.
    px.gamut = ColorGamut.DisplayP3
    var bad = replace_gamut(px, 2, 1, [9, 9, 9], ColorGamut.Srgb)
    check(len(bad) == 0, "malformed replace returns empty")
    check(px.gamut == ColorGamut.DisplayP3, "malformed replace keeps gamut")

    # Clearing via replace_gamut returns the previous bytes and resets gamut to Srgb.
    var none = List[UInt8]()
    var cleared = replace_gamut(px, 0, 0, none^, ColorGamut.DisplayP3)
    check(same(cleared, [255, 0, 0, 255, 0, 0, 0, 255]), "clear returns the previous frame")
    check(px.gamut == ColorGamut.Srgb, "clear resets gamut")


def test_display_p3_to_rgba_converts_straight_alpha_to_clamped_srgb() raises:
    var raw_p3: List[UInt8] = [
        255, 0, 0, 255,  # pure P3 red -> clamped sRGB red
        200, 120, 60, 255,  # warm P3 orange -> [213, 115, 42, 255]
        0, 200, 0, 255,  # P3 green -> [0, 204, 0, 255]
        30, 200, 220, 255,  # P3 cyan -> [0, 204, 223, 255]
        200, 120, 60, 128,  # translucent P3 orange (straight alpha; must NOT double-unpremultiply)
        128, 128, 128, 128,  # translucent D65 neutral gray (must stay [128, 128, 128, 128])
        0, 0, 0, 0,  # transparent black
    ]
    var expected_srgb: List[UInt8] = [
        255, 0, 0, 255,
        213, 115, 42, 255,
        0, 204, 0, 255,
        0, 204, 223, 255,
        213, 115, 42, 128,
        128, 128, 128, 128,
        0, 0, 0, 0,
    ]
    # Opaque Display P3 pixels match straight_rgba_for_gamut identically.
    var first4 = List[UInt8]()
    for i in range(16):
        first4.append(raw_p3[i])
    var conv = straight_rgba_for_gamut(first4, ColorGamut.DisplayP3)
    var want4 = List[UInt8]()
    for i in range(16):
        want4.append(expected_srgb[i])
    check(same(conv, want4), "straight_rgba_for_gamut opaque P3")

    var px = Pixels()
    set_gamut(px, 7, 1, raw_p3.copy(), ColorGamut.DisplayP3)
    check(px.gamut == ColorGamut.DisplayP3, "P3 tag")
    check(same(px.data, raw_p3), "raw P3 bytes kept")
    # to_rgba() returns clamped straight-alpha sRGB RGBA8.
    var out = to_rgba(px)
    check(out.ok and out.width == 7 and out.height == 1, "to_rgba size")
    check(same(out.bytes, expected_srgb), "to_rgba converts P3 to clamped sRGB")


def test_bt2020_pixels_preserve_gamut_and_convert_to_clamped_srgb() raises:
    var px = pixels_from_rgba_gamut(2, 1, [255, 255, 255, 255, 200, 120, 60, 255], ColorGamut.Bt2020)
    check(px.gamut == ColorGamut.Bt2020, "BT.2020 tag")
    var out = to_rgba(px)
    check(out.ok and out.width == 2 and out.height == 1, "bt2020 size")
    check(out.bytes[0] == 255 and out.bytes[1] == 255 and out.bytes[2] == 255 and out.bytes[3] == 255, "white stays white")
    check(out.bytes[4] > 200 and out.bytes[5] < 120 and out.bytes[6] < 60 and out.bytes[7] == 255, "BT.2020 orange widens to sRGB")


def test_update_rects_preserves_display_p3_gamut_on_fast_path() raises:
    var initial: List[UInt8] = [200, 120, 60, 255, 200, 120, 60, 255, 200, 120, 60, 255, 200, 120, 60, 255]
    var px = pixels_from_rgba_gamut(2, 2, initial.copy(), ColorGamut.DisplayP3)
    check(px.gamut == ColorGamut.DisplayP3, "initial P3")

    # Fast path (in-place patch on owned Rgba): keeps DisplayP3.
    var patched = initial.copy()
    patched[0] = 0
    patched[1] = 200
    patched[2] = 0
    patched[3] = 255
    var rects: List[Rect] = [Rect(0, 0, 1, 1)]
    update_rects(px, 2, 2, patched.copy(), rects)
    check(px.gamut == ColorGamut.DisplayP3, "update_rects keeps P3")
    var out = to_rgba(px)
    check(out.bytes[0] == 0 and out.bytes[1] == 204 and out.bytes[2] == 0 and out.bytes[3] == 255, "patched pixel converted")
    check(out.bytes[4] == 213 and out.bytes[5] == 115 and out.bytes[6] == 42 and out.bytes[7] == 255, "untouched pixel converted")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
