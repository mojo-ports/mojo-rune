# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/default_fonts_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests of `default_fonts.rs`. Not ported (build-system checks of the Rust crate, no Mojo
counterpart): `crate_local_font_assets_match_embedded_bytes_and_workspace_parity`,
`font_asset_parity_rejects_drift_and_missing_files`, `non_test_source_includes_stay_within_crate_root`,
`crate_root_include_scanner_catches_escape_and_ignores_comments_and_cfg_test` (scan Rust sources for
`include_bytes!` escapes) and `embedded_fonts_feature_split_gates_manifests_and_sources` (Cargo
feature gating). Run from the repository root."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_font.be import Tag
from rune_font.outline import OutlineSink
from rune_font.outline_glyph import outline_glyph
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.sfnt import FontRef
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_fonts.fonts_default import (
    BUNDLED_INTER_FAMILY,
    BundledInterMask,
    InterCache,
    UNPACKED_NATIVE_INTER_LENS,
    bundled_inter_weight,
)
from rune_text_fonts.fonts_inflate import inflate_raw_stream
from rune_text_fonts.fonts_weights import FaceWeights, register_canonical_blob_with
from rune_text_types.tt_locale import FontWeight
from rune_text_fonts.golden.golden_collection import read_file

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"
comptime ASSETS_DIR = "upstream/src/crates/rune-text-fonts/assets"


def native(i: Int) -> String:
    if i == 0:
        return "Inter-Regular.ttf"
    if i == 1:
        return "Inter-Medium.ttf"
    return "Inter-SemiBold.ttf"


struct RecordPen(OutlineSink, Copyable):
    var ops: List[UInt32]

    def __init__(out self):
        self.ops = List[UInt32]()

    def _f(mut self, x: Float32):
        self.ops.append(UInt32(x.to_bits()))

    def move_to(mut self, x: Float32, y: Float32):
        self.ops.append(0)
        self._f(x)
        self._f(y)

    def line_to(mut self, x: Float32, y: Float32):
        self.ops.append(1)
        self._f(x)
        self._f(y)

    def quad_to(mut self, cx: Float32, cy: Float32, x: Float32, y: Float32):
        self.ops.append(2)
        self._f(cx)
        self._f(cy)
        self._f(x)
        self._f(y)

    def curve_to(mut self, c1x: Float32, c1y: Float32, c2x: Float32, c2y: Float32, x: Float32, y: Float32):
        self.ops.append(3)
        self._f(c1x)
        self._f(c1y)
        self._f(c2x)
        self._f(c2y)
        self._f(x)
        self._f(y)

    def close(mut self):
        self.ops.append(4)


def draw(font: FontRef, gid: UInt16, mut scratch: GlyphScratch, mut cff: CffScratch) raises -> List[UInt32]:
    var pen = RecordPen()
    _ = outline_glyph(font, gid, List[Int16](), scratch, cff, pen)
    return pen.ops.copy()


def test_web_fonts_keep_every_outline_advance_and_mapping() raises:
    """The web copies drop only what Rune's own rasterizer never reads (TrueType hinting and glyph
    names): every glyph's outline and advance, the character map and the metrics match."""
    for k in range(3):
        var nat = read_file(ASSETS + native(k))
        var web = read_file(ASSETS + "web/" + native(k))
        var a = FontRef(nat.copy(), 0)
        var b = FontRef(web.copy(), 0)
        assert_true(len(web) < len(nat) * 3 // 4)
        assert_false(Bool(b.table_data(Tag.new("fpgm"))))
        assert_false(Bool(b.table_data(Tag.new("prep"))))
        assert_false(Bool(b.table_data(Tag.new("cvt "))))
        var ma = a.scaled_metrics(None, List[Int16]())
        var mb = b.scaled_metrics(None, List[Int16]())
        assert_equal(ma.units_per_em, mb.units_per_em)
        assert_equal(ma.glyph_count, mb.glyph_count)
        assert_equal(ma.ascent, mb.ascent)
        assert_equal(ma.descent, mb.descent)
        assert_equal(ma.leading, mb.leading)
        assert_equal(ma.is_monospace, mb.is_monospace)
        var count = Int(ma.glyph_count)
        var ca = a.cmap()
        var cb = b.cmap()
        for c in range(0x110000):
            if c >= 0xD800 and c < 0xE000:
                continue
            var ga = ca.map_codepoint(UInt32(c))
            var gb = cb.map_codepoint(UInt32(c))
            if Bool(ga) != Bool(gb) or (Bool(ga) and ga.value() != gb.value()):
                raise Error("cmap differs at " + String(c))
        var scratch = GlyphScratch()
        var cff = CffScratch()
        for g in range(count):
            var gid = UInt16(g)
            var wa = a.advance_width(gid, None)
            var wb = b.advance_width(gid, None)
            if Bool(wa) != Bool(wb) or (Bool(wa) and wa.value() != wb.value()):
                raise Error("advance differs for glyph " + String(g))
            if draw(a, gid, scratch, cff) != draw(b, gid, scratch, cff):
                raise Error("outline differs for glyph " + String(g))


def test_canonical_bundled_inter_registers_all_three_weights_without_scanning_name_aliases() raises:
    var ids = BlobIds()
    var inter = InterCache(String(ASSETS_DIR))
    var collection = FontCollection()
    var aliases = FamilyAliases()
    var r = inter.register_boot_fonts_with(collection, aliases, List[List[UInt8]](), List[FaceWeights](), ids)
    assert_true(len(r[0]) > 0)  # bundled Inter must register at least one family id
    assert_equal(aliases.len(), 0)  # canonical registration skips name-table alias scans
    var inter_id = collection.family_id(String(BUNDLED_INTER_FAMILY)).value()
    var weights = List[Float32]()
    for f in collection.families[Int(inter_id.raw)].faces:
        weights.append(f.weight)
    for i in range(3):
        var found = False
        for w in weights:
            if w == bundled_inter_weight(i):
                found = True
        assert_true(found)

    # O(1) FaceWeights override works identically via `register_canonical_blob_with`.
    var custom = FontCollection()
    var overrides = List[FaceWeights]()
    overrides.append(FaceWeights("Inter", 500.0, 450.0, 550.0))
    var blob = FontBlob(read_file(ASSETS + native(1)), ids)
    var added = register_canonical_blob_with(custom, blob, "Inter", 500.0, overrides)
    assert_equal(len(added), 1)
    var cw = List[Float32]()
    for f in custom.families[Int(added[0].raw)].faces:
        cw.append(f.weight)
    assert_equal(len(cw), 1)
    assert_equal(cw[0], 550.0)


struct WebCounts(Copyable):
    var registered: Int
    var has_inter: Bool
    var inter_count: Int
    var mono_count: Int

    def __init__(out self, registered: Int, has_inter: Bool, inter_count: Int, mono_count: Int):
        self.registered = registered
        self.has_inter = has_inter
        self.inter_count = inter_count
        self.mono_count = mono_count


def run_web(fonts: List[List[UInt8]], embed_inter: Bool, embed_mono: Bool) raises -> WebCounts:
    var ids = BlobIds()
    var inter = InterCache(String(ASSETS_DIR))
    var collection = FontCollection()
    var aliases = FamilyAliases()
    var r = inter.register_web_boot_fonts_with(
        collection, aliases, fonts, List[FaceWeights](), embed_inter, embed_mono, ids
    )
    var inter_count = 0
    var inter_id = collection.family_id("Inter")
    if inter_id:
        inter_count = len(collection.families[Int(inter_id.value().raw)].faces)
    var mono_count = 0
    var mono_id = collection.family_id("IBM Plex Mono")
    if mono_id:
        mono_count = len(collection.families[Int(mono_id.value().raw)].faces)
    return WebCounts(len(r[0]), r[1], inter_count, mono_count)


def test_web_boot_registration_honors_all_four_embedded_family_combinations() raises:
    var plex = read_file(ASSETS + "IBMPlexMono-Regular.ttf")
    var inter0 = read_file(ASSETS + "Inter-Regular.ttf")
    var none = List[List[UInt8]]()
    var ei: List[Bool] = [True, True, False, False]
    var em: List[Bool] = [True, False, True, False]
    var exp_inter: List[Int] = [3, 3, 0, 0]
    var exp_mono: List[Int] = [1, 0, 1, 0]
    for k in range(4):
        var r = run_web(none, ei[k], em[k])
        assert_equal(r.has_inter, ei[k])
        assert_equal(r.inter_count, exp_inter[k])
        assert_equal(r.mono_count, exp_mono[k])
        assert_equal(r.registered == 0, (not ei[k]) and (not em[k]))

    # Non-empty AppSpec::fonts supplying IBM Plex Mono: bundled Inter fills in only when
    # embed_inter is true, and IBM Plex Mono is never duplicated.
    var with_plex = List[List[UInt8]]()
    with_plex.append(plex.copy())
    for k in range(4):
        var r = run_web(with_plex, ei[k], em[k])
        assert_equal(r.registered, 1)
        assert_equal(r.has_inter, ei[k])
        assert_equal(r.inter_count, exp_inter[k])
        assert_equal(r.mono_count, 1)

    # Supplying Inter: bundled Inter is never registered, bundled Plex Mono fills in with embed_mono.
    var with_inter = List[List[UInt8]]()
    with_inter.append(inter0.copy())
    var exp_mono2: List[Int] = [1, 0, 1, 0]
    for k in range(4):
        var r = run_web(with_inter, ei[k], em[k])
        assert_equal(r.registered, 1)
        assert_false(r.has_inter)
        assert_equal(r.inter_count, 1)
        assert_equal(r.mono_count, exp_mono2[k])


def test_packed_native_inter_inflates_byte_for_byte_and_shrinks_binary_payload() raises:
    var raw_total = 0
    var packed_total = 0
    var lens = UNPACKED_NATIVE_INTER_LENS
    var ids = BlobIds()
    var cache = InterCache(String(ASSETS_DIR))
    for i in range(3):
        var on_disk = read_file(ASSETS + native(i))
        var packed = read_file(ASSETS + native(i) + ".deflate")
        var expected = lens[0] if i == 0 else (lens[1] if i == 1 else lens[2])
        assert_equal(expected, len(on_disk))
        var direct = List[UInt8]()
        var consumed = inflate_raw_stream(packed, 0, direct, 1048576)
        assert_equal(consumed, len(packed))
        assert_equal(len(direct), expected)
        assert_true(direct == on_disk)
        raw_total += len(on_disk)
        packed_total += len(packed)
        assert_true(len(packed) < len(on_disk) * 2 // 3)
        var blob_a = cache.blob(i, ids)
        var blob_b = cache.blob(i, ids)
        assert_equal(blob_a.id(), blob_b.id())  # the cached blob (and id) is reused
        assert_true(blob_a.data == on_disk)
    assert_true(packed_total < raw_total * 6 // 10)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
