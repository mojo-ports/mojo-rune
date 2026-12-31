# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/fonts_tests/collection_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text.analyze_core import (
    AnalysisMode,
    LineBreakConfig,
    NoWrapRange,
)
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.mod import EngineScratch
from rune_text.engine.shaper.cluster_map import (
    GraphemeCluster,
    select_face_for_cluster,
)
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import (
    FamilyId,
    FontCollection,
    FontInfoOverride,
    GenericFamily,
)
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_types.engine_types import BaseDirection, InlineBox
from rune_text_types.tt_locale import (
    Attributes,
    FallbackKey,
    FontStyle,
    FontWeight,
    FontWidth,
    Script,
)
from rune_unicode.utf8 import cp_at, utf8_len

comptime FONT_ASSETS = "upstream/src/crates/rune-text-fonts/assets/"
comptime GEIST_VAR_PATH = "upstream/src/www/public/fonts/geist.ttf"


def _read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _append_u16(mut out: List[UInt8], value: UInt16):
    out.append(UInt8(value >> 8))
    out.append(UInt8(value & 0xFF))


def _append_u32(mut out: List[UInt8], value: UInt32):
    out.append(UInt8((value >> 24) & 0xFF))
    out.append(UInt8((value >> 16) & 0xFF))
    out.append(UInt8((value >> 8) & 0xFF))
    out.append(UInt8(value & 0xFF))


def _write_u16(mut out: List[UInt8], at: Int, value: UInt16):
    out[at] = UInt8(value >> 8)
    out[at + 1] = UInt8(value & 0xFF)


def _read_u16(bytes: List[UInt8], at: Int) -> UInt16:
    return (UInt16(bytes[at]) << 8) | UInt16(bytes[at + 1])


def _read_u32(bytes: List[UInt8], at: Int) -> UInt32:
    return (UInt32(bytes[at]) << 24) | (UInt32(bytes[at + 1]) << 16) | (
        UInt32(bytes[at + 2]) << 8
    ) | UInt32(bytes[at + 3])


def _write_u32(mut out: List[UInt8], at: Int, value: UInt32):
    out[at] = UInt8((value >> 24) & 0xFF)
    out[at + 1] = UInt8((value >> 16) & 0xFF)
    out[at + 2] = UInt8((value >> 8) & 0xFF)
    out[at + 3] = UInt8(value & 0xFF)


def _append_utf16(mut out: List[UInt8], text: String):
    var bytes = text.as_bytes()
    var at = 0
    while at < len(bytes):
        var cp = cp_at(bytes, at)
        if cp <= 0xFFFF:
            _append_u16(out, UInt16(cp))
        else:
            var adjusted = cp - 0x10000
            _append_u16(out, UInt16(0xD800 + (adjusted >> 10)))
            _append_u16(out, UInt16(0xDC00 + (adjusted & 0x3FF)))
        at += utf8_len(bytes[at])


def _append_table_record(
    mut out: List[UInt8], tag: UInt32, offset: UInt32, size: UInt32
):
    _append_u32(out, tag)
    _append_u32(out, 0)
    _append_u32(out, offset)
    _append_u32(out, size)


def _append_table_data(mut out: List[UInt8], data: List[UInt8]):
    for byte in data:
        out.append(byte)
    while len(out) % 4 != 0:
        out.append(UInt8(0))


def _make_name_table(family: String) -> List[UInt8]:
    var names: List[String] = [family, "Regular", family]
    var ids: List[UInt16] = [1, 2, 4]
    var strings = List[UInt8]()
    var records = List[UInt8]()
    for i in range(3):
        var start = len(strings)
        _append_utf16(strings, names[i])
        _append_u16(records, 3)
        _append_u16(records, 1)
        _append_u16(records, 0x0409)
        _append_u16(records, ids[i])
        _append_u16(records, UInt16(len(strings) - start))
        _append_u16(records, UInt16(start))
    var name = List[UInt8]()
    _append_u16(name, 0)
    _append_u16(name, 3)
    _append_u16(name, UInt16(6 + len(records)))
    for byte in records:
        name.append(byte)
    for byte in strings:
        name.append(byte)
    return name^


def _make_os2(weight: UInt16) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(78):
        out.append(UInt8(0))
    _write_u16(out, 4, weight)
    _write_u16(out, 6, 5)
    _write_u16(out, 62, 0x0040)
    return out^


def _make_cmap_ranges(
    ranges: List[Tuple[UInt32, UInt32]]
) -> List[UInt8]:
    var out = List[UInt8]()
    _append_u16(out, 0)
    _append_u16(out, 1)
    _append_u16(out, 3)
    _append_u16(out, 10)
    _append_u32(out, 12)
    _append_u16(out, 12)
    _append_u16(out, 0)
    _append_u32(out, UInt32(16 + len(ranges) * 12))
    _append_u32(out, 0)
    _append_u32(out, UInt32(len(ranges)))
    var next_gid = UInt32(1)
    for i in range(len(ranges)):
        var start = ranges[i][0]
        var end = ranges[i][1]
        _append_u32(out, start)
        _append_u32(out, end)
        _append_u32(out, next_gid)
        next_gid += end - start + 1
    return out^


def _build_sfnt(
    os2: List[UInt8], cmap: List[UInt8], fvar: List[UInt8], name: List[UInt8]
) -> List[UInt8]:
    var has_fvar = len(fvar) > 0
    var table_count = 4 if has_fvar else 3
    var out = List[UInt8]()
    _append_u32(out, 0x00010000)
    _append_u16(out, UInt16(table_count))
    _append_u16(out, 0)
    _append_u16(out, 0)
    _append_u16(out, 0)
    var offset = UInt32(12 + table_count * 16)
    _append_table_record(out, 0x4F532F32, offset, UInt32(len(os2)))
    offset = (offset + UInt32(len(os2)) + 3) & 0xFFFFFFFC
    _append_table_record(out, 0x636D6170, offset, UInt32(len(cmap)))
    offset = (offset + UInt32(len(cmap)) + 3) & 0xFFFFFFFC
    if has_fvar:
        _append_table_record(out, 0x66766172, offset, UInt32(len(fvar)))
        offset = (offset + UInt32(len(fvar)) + 3) & 0xFFFFFFFC
    _append_table_record(out, 0x6E616D65, offset, UInt32(len(name)))
    _append_table_data(out, os2)
    _append_table_data(out, cmap)
    if has_fvar:
        _append_table_data(out, fvar)
    _append_table_data(out, name)
    return out^


def _build_ranges_sfnt(
    family: String, ranges: List[Tuple[UInt32, UInt32]]
) -> List[UInt8]:
    var no_fvar = List[UInt8]()
    return _build_sfnt(
        _make_os2(400),
        _make_cmap_ranges(ranges),
        no_fvar,
        _make_name_table(family),
    )


def _build_var_sfnt(
    family: String, localized: Optional[String], max_weight: UInt16
) -> List[UInt8]:
    var entries: List[Tuple[UInt16, UInt16, String]] = []
    entries.append((UInt16(0x0409), UInt16(1), family))
    entries.append((UInt16(0x0409), UInt16(2), "Medium"))
    entries.append((UInt16(0x0409), UInt16(4), family))
    if localized:
        entries.append((UInt16(0x0404), UInt16(1), localized.value()))
    for i in range(len(entries)):
        for j in range(i + 1, len(entries)):
            if entries[j][0] < entries[i][0] or (
                entries[j][0] == entries[i][0] and entries[j][1] < entries[i][1]
            ):
                var tmp = entries[i]
                entries[i] = entries[j]
                entries[j] = tmp
    var strings = List[UInt8]()
    var records = List[UInt8]()
    for i in range(len(entries)):
        var start = len(strings)
        _append_utf16(strings, entries[i][2])
        _append_u16(records, 3)
        _append_u16(records, 1)
        _append_u16(records, entries[i][0])
        _append_u16(records, entries[i][1])
        _append_u16(records, UInt16(len(strings) - start))
        _append_u16(records, UInt16(start))
    var name = List[UInt8]()
    _append_u16(name, 0)
    _append_u16(name, UInt16(len(entries)))
    _append_u16(name, UInt16(6 + len(records)))
    for byte in records:
        name.append(byte)
    for byte in strings:
        name.append(byte)

    var fvar = List[UInt8]()
    for value in [1, 0, 16, 2, 1, 20, 0, 8]:
        _append_u16(fvar, UInt16(value))
    _append_u32(fvar, 0x77676874)
    _append_u32(fvar, UInt32(100 << 16))
    _append_u32(fvar, UInt32(500 << 16))
    _append_u32(fvar, UInt32(max_weight) << 16)
    _append_u16(fvar, 0)
    _append_u16(fvar, 256)

    var cjk_ranges: List[Tuple[UInt32, UInt32]] = []
    cjk_ranges.append((UInt32(0x4E00), UInt32(0x9FFF)))
    return _build_sfnt(
        _make_os2(500),
        _make_cmap_ranges(cjk_ranges),
        fvar,
        name
    )


def _pack_ttc(fonts: List[List[UInt8]]) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(0x74))
    out.append(UInt8(0x74))
    out.append(UInt8(0x63))
    out.append(UInt8(0x66))
    _append_u16(out, 1)
    _append_u16(out, 0)
    _append_u32(out, UInt32(len(fonts)))
    for _ in range(len(fonts)):
        _append_u32(out, 0)
    for i in range(len(fonts)):
        while len(out) % 4 != 0:
            out.append(UInt8(0))
        var face_start = len(out)
        _write_u32(out, 12 + i * 4, UInt32(face_start))
        for byte in fonts[i]:
            out.append(byte)
        var table_count = Int(_read_u16(fonts[i], 4))
        for table_idx in range(table_count):
            var offset_at = face_start + 12 + table_idx * 16 + 8
            var old_offset = _read_u32(out, offset_at)
            _write_u32(out, offset_at, old_offset + UInt32(face_start))
    return out^


def _one(id: FamilyId) -> List[FamilyId]:
    var out: List[FamilyId] = []
    out.append(id)
    return out^


def _make_mixed_collection() raises -> FontCollection:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(FONT_ASSETS + "Inter-Regular.ttf"), None
    )
    _ = collection.register_fonts(
        _read_file(FONT_ASSETS + "Inter-SemiBold.ttf"), None
    )
    _ = collection.register_fonts(_read_file(GEIST_VAR_PATH), None)
    var inter = collection.family_id("Inter").value()
    var geist = collection.family_id("Geist").value()
    var sans = List[FamilyId]()
    sans.append(inter)
    sans.append(geist)
    collection.set_generic_families(GenericFamily.SansSerif, sans)
    var geist_fallback = _one(geist)
    _ = collection.set_fallbacks(
        FallbackKey(Script.from_str("Deva"), None), geist_fallback
    )
    _ = collection.set_fallbacks(
        FallbackKey(Script.from_str("Hang"), None), geist_fallback
    )
    return collection^


def _assert_shape_parity(a: ShapedParagraph, b: ShapedParagraph) raises:
    assert_equal(len(a.runs), len(b.runs))
    assert_equal(len(a.clusters), len(b.clusters))
    assert_equal(len(a.glyphs), len(b.glyphs))
    for i in range(len(a.runs)):
        assert_equal(a.runs[i].byte_start, b.runs[i].byte_start)
        assert_equal(a.runs[i].byte_end, b.runs[i].byte_end)
        assert_equal(a.runs[i].advance.to_bits(), b.runs[i].advance.to_bits())
        assert_equal(a.runs[i].flags, b.runs[i].flags)
    for i in range(len(a.clusters)):
        assert_equal(a.clusters[i].byte_start, b.clusters[i].byte_start)
        assert_equal(a.clusters[i].byte_len, b.clusters[i].byte_len)
        assert_equal(
            a.clusters[i].advance.to_bits(), b.clusters[i].advance.to_bits()
        )
        assert_equal(a.clusters[i].glyph_data, b.clusters[i].glyph_data)
        assert_equal(a.clusters[i].flags, b.clusters[i].flags)
    for i in range(len(a.glyphs)):
        assert_equal(a.glyphs[i].id, b.glyphs[i].id)
        assert_equal(a.glyphs[i].x.to_bits(), b.glyphs[i].x.to_bits())
        assert_equal(a.glyphs[i].y.to_bits(), b.glyphs[i].y.to_bits())
        assert_equal(
            a.glyphs[i].advance.to_bits(), b.glyphs[i].advance.to_bits()
        )


def test_nfd_decomposition_fallback_does_not_beat_later_direct_cmap() raises:
    var nfd = FontCollection()
    var decomp_ranges: List[Tuple[UInt32, UInt32]] = []
    decomp_ranges.append((UInt32(0x20), UInt32(0x7E)))
    decomp_ranges.append((UInt32(0x300), UInt32(0x308)))
    _ = nfd.register_fonts(
        _build_ranges_sfnt("DecompOnly", decomp_ranges), None
    )
    var direct_ranges: List[Tuple[UInt32, UInt32]] = []
    direct_ranges.append((UInt32(0xE9), UInt32(0xE9)))
    _ = nfd.register_fonts(
        _build_ranges_sfnt("DirectOnly", direct_ranges), None
    )
    var decomp_id = nfd.family_id("DecompOnly").value()
    var direct_id = nfd.family_id("DirectOnly").value()
    var families = FamilyStack()
    families.push(decomp_id)
    families.push(direct_id)
    var cluster = GraphemeCluster()
    cluster.chars.append((UInt32(0xE9), False, True))
    var family_buf = List[FamilyId]()
    var selected = select_face_for_cluster(
        nfd,
        families,
        Attributes.default(),
        Script.from_str("Latn"),
        None,
        cluster,
        family_buf,
    )
    assert_true(selected)
    assert_true(selected.value().family.value() == direct_id)


def test_mixed_script_collections_shape_with_zero_ulp_parity() raises:
    var private_collection = _make_mixed_collection()
    # Mojo's FontCollection has no make_shared/COW API. Two separately built collections
    # cover the observable content-parity behavior without claiming shared-storage semantics.
    var independent_collection = _make_mixed_collection()
    var inter = private_collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(inter)
    var span = SpanInput.plain(families^, 15.0)
    var overrides = List[SpanInput]()
    var boxes = List[InlineBox]()
    var no_wrap = List[NoWrapRange]()
    var samples: List[String] = [
        "fi fl ffi office waffle -> <= >= !=",
        "café é ä ñ Å",
        "Hello नमस्ते क्ष 한글 각 مرحبا 世界",
    ]
    var scratch_a = EngineScratch.new()
    var scratch_b = EngineScratch.new()
    for text in samples:
        var a = scratch_a.shape_paragraph(
            text,
            span.copy(),
            overrides,
            boxes,
            no_wrap,
            BaseDirection.Auto,
            AnalysisMode.default(),
            LineBreakConfig.default(),
            True,
            private_collection,
        )
        var b = scratch_b.shape_paragraph(
            text,
            span.copy(),
            overrides,
            boxes,
            no_wrap,
            BaseDirection.Auto,
            AnalysisMode.default(),
            LineBreakConfig.default(),
            True,
            independent_collection,
        )
        _assert_shape_parity(a, b)


def test_hidden_pingfang_faces_alias_and_variable_weight_selection() raises:
    var f0 = _build_var_sfnt("PingFang TC", Optional[String]("蘋方-繁"), 600)
    var f1 = _build_var_sfnt(".PingFang TC", Optional[String](".蘋方-繁"), 900)
    var f2 = _build_var_sfnt(".PingFang UI TC", None, 900)
    var f3 = _build_var_sfnt(".PingFang Watch TC", None, 900)
    var fonts: List[List[UInt8]] = []
    fonts.append(f0.copy())
    fonts.append(f1.copy())
    fonts.append(f2.copy())
    fonts.append(f3.copy())
    var ttc = _pack_ttc(fonts)
    var collection = FontCollection()
    var registered = collection.register_fonts(ttc.copy(), None)
    var aliases = FamilyAliases()
    aliases.record_faces(collection, ttc.copy(), registered)
    var tc = collection.family_id("PingFang TC").value()
    assert_false(Bool(collection.family_id(".PingFang TC")))
    var ui = collection.family_id(".PingFang UI TC").value()
    var watch = collection.family_id(".PingFang Watch TC").value()
    assert_true(tc != ui)
    assert_true(tc != watch)
    assert_true(ui != watch)
    for alias in [".PingFang TC", "蘋方-繁", ".蘋方-繁"]:
        var resolved = aliases.resolve_id(collection, alias)
        assert_true(Bool(resolved))
        assert_true(resolved.value() == tc)
    var families = _one(tc)
    for weight in [Float32(400.0), Float32(440.0), Float32(600.0)]:
        var attrs = Attributes.new(
            FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(weight)
        )
        var matched = collection.first_matching_face(families, attrs)
        assert_true(Bool(matched))
        assert_equal(matched.value().face.index, UInt32(0))
    for weight in [Float32(670.0), Float32(700.0), Float32(800.0), Float32(900.0)]:
        var attrs = Attributes.new(
            FontWidth.NORMAL(), FontStyle.Normal(), FontWeight.new(weight)
        )
        var matched = collection.first_matching_face(families, attrs)
        assert_true(Bool(matched))
        assert_equal(matched.value().face.index, UInt32(1))
    var override = FontInfoOverride(
        Optional[String](".PingFang TC"), None, None, None
    )
    var override_id = collection.register_fonts(f1.copy(), override^)[0].family
    assert_true(override_id != tc)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
