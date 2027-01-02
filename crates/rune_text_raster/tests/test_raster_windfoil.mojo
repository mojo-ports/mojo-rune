# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/windfoil_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Face classification and outline hinting policy tests."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_font.sfnt import FontRef
from rune_text_raster.raster.windfoil.mod import (
    CJK_HINT_MAX,
    GASP_CACHE_SLOTS,
    GaspCache,
    face_kind,
    gasp_grid_fits,
    gpu_mask_needs_cg_hint,
    is_tt_hinted,
    outline_hinting_with,
    pen_phase,
    smoothing_from_key_tag,
)
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_raster.atlas.place import Face, FaceFont
from rune_text_raster.raster.state import RasterState
from rune_text_raster.shared.face_kind import FaceKind
from rune_text_raster.outline.mod import Hinting
from rune_text_types.tt_raster import FontSmoothing, WINDFOIL_KEY


def _append_u16_be(mut bytes: List[UInt8], value: UInt16):
    bytes.append(UInt8(value >> 8))
    bytes.append(UInt8(value & UInt16(0xFF)))


def _append_u32_be(mut bytes: List[UInt8], value: UInt32):
    bytes.append(UInt8(value >> 24))
    bytes.append(UInt8((value >> 16) & UInt32(0xFF)))
    bytes.append(UInt8((value >> 8) & UInt32(0xFF)))
    bytes.append(UInt8(value & UInt32(0xFF)))


def _empty_font() raises -> FontRef:
    var bytes = List[UInt8]()
    _append_u32_be(bytes, UInt32(0x00010000))
    _append_u16_be(bytes, 0)
    _append_u16_be(bytes, 0)
    _append_u16_be(bytes, 0)
    _append_u16_be(bytes, 0)
    return FontRef(bytes^)


def _font_with_table(tag: UInt32, payload: List[UInt8]) raises -> FontRef:
    var bytes = List[UInt8]()
    _append_u32_be(bytes, UInt32(0x00010000))
    _append_u16_be(bytes, 1)
    _append_u16_be(bytes, 0)
    _append_u16_be(bytes, 0)
    _append_u16_be(bytes, 0)
    _append_u32_be(bytes, tag)
    _append_u32_be(bytes, 0)
    _append_u32_be(bytes, UInt32(28))
    _append_u32_be(bytes, UInt32(len(payload)))
    for byte in payload:
        bytes.append(byte)
    return FontRef(bytes^)


def _u16(value: Int) -> List[UInt8]:
    var bytes = List[UInt8]()
    _append_u16_be(bytes, UInt16(value))
    return bytes^


def _u32(value: UInt32) -> List[UInt8]:
    var bytes = List[UInt8]()
    _append_u32_be(bytes, value)
    return bytes^


def _is_mono(hint: Hinting) -> Bool:
    match hint:
        case Hinting.Mono(_):
            return True
        case _:
            return False


def _is_tt(hint: Hinting) -> Bool:
    match hint:
        case Hinting.TrueType(_):
            return True
        case _:
            return False


def _face_from_bytes(data: List[UInt8], id: UInt64) -> Face:
    var ids = BlobIds()
    var blob = FontBlob.from_raw_parts(data.copy(), id, ids)
    return Face(FaceFont(blob^, 0), 14.0, 0, 0, False, 11.0)


def test_face_kinds_select_color_platform_cjk_hinted_and_plain() raises:
    var plain = _empty_font()
    assert_true(face_kind(plain) == FaceKind.Plain)

    var color = _font_with_table(UInt32(0x434F4C52), _u32(UInt32(0)))
    assert_true(face_kind(color) == FaceKind.Color)

    var platform = _font_with_table(UInt32(0x6876676C), _u32(UInt32(0)))
    assert_true(face_kind(platform) == FaceKind.Platform)

    var hinted = _font_with_table(UInt32(0x6670676D), _u32(UInt32(0)))
    assert_true(face_kind(hinted) == FaceKind.Hinted)

    var os2 = List[UInt8](length=50, fill=UInt8(0))
    var bits = UInt32(1) << 17
    for i in range(4):
        os2[46 + i] = UInt8((bits >> UInt32(24 - 8 * i)) & UInt32(0xFF))
    var cjk = _font_with_table(UInt32(0x4F532F32), os2)
    assert_true(face_kind(cjk) == FaceKind.Cjk)


def test_cjk_hinting_and_key_tag_policy() raises:
    var small = outline_hinting_with(
        FontSmoothing.Windfoil, FaceKind.Cjk, Float32(14), Optional[Bool]()
    )
    assert_true(Bool(small))
    assert_true(_is_mono(small.value()))
    assert_true(is_tt_hinted(small.value()))

    var high_dpi = outline_hinting_with(
        FontSmoothing.Windfoil, FaceKind.Cjk, Float32(17), Optional[Bool]()
    )
    assert_true(Bool(high_dpi))
    assert_true(_is_tt(high_dpi.value()))

    var lcd = outline_hinting_with(
        FontSmoothing.WindfoilRgb, FaceKind.Cjk, Float32(12), Optional[Bool]()
    )
    assert_true(Bool(lcd))
    assert_true(_is_tt(lcd.value()))

    var large = outline_hinting_with(
        FontSmoothing.Windfoil, FaceKind.Cjk, CJK_HINT_MAX + 1.0, Optional[Bool]()
    )
    assert_true(Bool(large))
    match large.value():
        case Hinting.None_():
            pass
        case _:
            assert_true(False)

    var rgb_tag = WINDFOIL_KEY | UInt8(5)
    var decoded = smoothing_from_key_tag(rgb_tag | UInt8(0x20))
    assert_true(Bool(decoded))
    assert_true(decoded.value() == FontSmoothing.WindfoilRgb)
    assert_true(gpu_mask_needs_cg_hint(WINDFOIL_KEY))
    assert_false(gpu_mask_needs_cg_hint(rgb_tag))
    assert_false(Bool(smoothing_from_key_tag(UInt8(0x80))))


def test_gasp_grid_fit_and_direct_mapped_cache_collision() raises:
    var gasp = List[UInt8]()
    _append_u16_be(gasp, 0)
    _append_u16_be(gasp, 2)
    _append_u16_be(gasp, 10)
    _append_u16_be(gasp, 1)
    _append_u16_be(gasp, UInt16.max)
    _append_u16_be(gasp, 0)
    var low = _font_with_table(UInt32(0x67617370), gasp.copy())
    var high_gasp = gasp.copy()
    high_gasp[6] = UInt8(0)
    high_gasp[7] = UInt8(0)
    high_gasp[10] = UInt8(0)
    high_gasp[11] = UInt8(5)
    var high = _font_with_table(UInt32(0x67617370), high_gasp)
    assert_true(gasp_grid_fits(low.copy(), Float32(7)))
    assert_false(gasp_grid_fits(low.copy(), Float32(21)))

    var cache = GaspCache()
    var id_a = UInt64(0x20000001)
    var id_b = id_a + UInt64(GASP_CACHE_SLOTS)
    assert_equal(cache.slot(id_a, 0), cache.slot(id_b, 0))
    var a = cache.grid_fits(id_a, 0, Float32(7), low.copy())
    assert_true(Bool(a) and a.value())
    var warm = cache.grid_fits(id_a, 0, Float32(21), low.copy())
    assert_true(Bool(warm))
    assert_false(warm.value())

    var b = cache.grid_fits(id_b, 0, Float32(21), high.copy())
    assert_true(Bool(b) and b.value())
    var after_collision = cache.grid_fits(id_a, 0, Float32(21), low.copy())
    assert_true(Bool(after_collision))
    assert_false(after_collision.value())


def test_whole_pixel_and_subpixel_pen_phase() raises:
    assert_equal(pen_phase(False, 15), (Float32(0.25), Float32(0.0)))
    assert_equal(pen_phase(True, 29), (Float32(0.0), Float32(0.0)))
    assert_equal(pen_phase(True, 30), (Float32(0.0), Float32(1.0)))


def test_prepare_outline_run_caches_face_kind_and_rejects_non_outline_faces() raises:
    var bytes = _empty_font()
    var plain = _face_from_bytes(bytes.data, UInt64(101))
    var raster = RasterState.empty()
    var run = raster.prepare_outline_run(
        FontSmoothing.Windfoil, plain.copy(), List[Int16](), Float32(1), UInt32(0)
    )
    assert_true(Bool(run))
    assert_equal(run.value().ppem, Float32(14))
    assert_true(plain.font.data.id() in raster.masks.font_hashes)
    assert_equal(len(raster.outline_coords), 0)

    var color_ref = _font_with_table(UInt32(0x434F4C52), _u32(UInt32(0)))
    var color_face = _face_from_bytes(color_ref.data, UInt64(102))
    assert_false(Bool(raster.prepare_outline_run(
        FontSmoothing.WindfoilChromium,
        color_face.copy(),
        List[Int16](),
        Float32(1),
        UInt32(0),
    )))

    var hvgl_ref = _font_with_table(UInt32(0x6876676C), _u32(UInt32(0)))
    var hvgl_face = _face_from_bytes(hvgl_ref.data, UInt64(103))
    assert_false(Bool(raster.prepare_outline_run(
        FontSmoothing.Windfoil, hvgl_face.copy(), List[Int16](), Float32(1), UInt32(0)
    )))

    var invalid_data = List[UInt8]()
    invalid_data.append(0)
    invalid_data.append(0)
    invalid_data.append(0)
    invalid_data.append(0)
    var invalid = _face_from_bytes(invalid_data, UInt64(104))
    assert_false(Bool(raster.prepare_outline_run(
        FontSmoothing.Windfoil, invalid.copy(), List[Int16](), Float32(1), UInt32(0)
    )))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
