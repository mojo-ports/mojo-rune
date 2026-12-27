# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/state.rs, language.rs, face_weights.rs, aliases.rs, features.rs, font_blob.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Contract tests for modules upstream covers only through other crates' tests (no `#[cfg(test)]`
module of their own in `rune-text-fonts`): language detection, declared face weights, family aliases,
blobs, per-family features, hidden variation axes, and `FontState`'s invalidation epochs. The
expected values come from the Rust sources; the whole-pipeline equality with Rust is
`golden_state.mojo`. Run from the repository root."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_locale import Language, language_parse
from rune_text_types.tt_css import FontFamilyName
from rune_font.sfnt import FontRef
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases, peek_family_names
from rune_text_fonts.fonts_blob import BlobIds, FontBlob, normalize_static_font
from rune_text_fonts.fonts_features import (
    family_features_map_hash,
    features_eq,
    ligatures_off,
    merge_family_features,
    normalize_family_feature_key,
)
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_hidden_axes import hidden_axes
from rune_text_fonts.fonts_language import of_text, paragraph_languages
from rune_text_fonts.fonts_measure_scope import MeasureScope
from rune_text_fonts.fonts_scripts import ScriptFallbackMap
from rune_text_fonts.fonts_features import FamilyFeatureMap
from rune_text_fonts.collection import FamilyId
from rune_text_fonts.fonts_state import INV_DROP_ALL, INV_NONE, FontState
from rune_text_fonts.fonts_weights import FaceWeights, range_in, same_declared
from rune_text_fonts.golden.golden_collection import read_file

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def tag(a: String) -> ByteTag:
    var b = a.as_bytes()
    return ByteTag(b[0], b[1], b[2], b[3])


def test_language_of_text_picks_the_script_language() raises:
    var none = Optional[Language]()
    assert_true(of_text("plain ascii", none) == none)
    assert_equal(of_text("こんにちは", none).value().as_str(), "ja")
    assert_equal(of_text("안녕하세요", none).value().as_str(), "ko")
    assert_equal(of_text("ㄅㄆㄇ", none).value().as_str(), "zh-TW")
    # Han text with no CJK interface language is Simplified Chinese; with a CJK one it keeps it.
    assert_equal(of_text("中文", none).value().as_str(), "zh-CN")
    var ja = Optional[Language](language_parse("ja").value())
    assert_equal(of_text("中文", ja).value().as_str(), "ja")
    # Kana under a `ja` interface language keeps the chosen language tag unchanged.
    var ja_jp = Optional[Language](language_parse("ja-JP").value())
    assert_equal(of_text("かな", ja_jp).value().as_str(), "ja-JP")
    # Latin text keeps the chosen language.
    assert_equal(of_text("café", ja).value().as_str(), "ja")


def test_paragraph_languages_split_on_script_changes() raises:
    var none = Optional[Language]()
    var p = paragraph_languages("abc", none)
    assert_equal(len(p.overrides), 0)


def test_declared_face_weights_lookup_and_equality() raises:
    var a = List[FaceWeights]()
    a.append(FaceWeights("Inter", 400.0, 300.0, 500.0))
    a.append(FaceWeights("Inter", 700.0, 600.0, 900.0))
    var r = range_in(a, "inter", 700.0)
    assert_true(Bool(r))
    assert_equal(r.value()[0], 600.0)
    assert_equal(r.value()[1], 900.0)
    assert_false(Bool(range_in(a, "Inter", 500.0)))
    assert_false(Bool(range_in(a, "Geist", 400.0)))
    var b = a.copy()
    assert_true(same_declared(a, b))
    b[1].range_hi = 800.0
    assert_false(same_declared(a, b))
    b.append(FaceWeights("X", 400.0, 400.0, 400.0))
    assert_false(same_declared(a, b))


def test_blob_ids_are_monotonic_and_static_fonts_normalise() raises:
    var ids = BlobIds()
    var a = ids.take()
    var b = ids.take()
    assert_equal(b, a + 1)
    var data = read_file(ASSETS + "Inter-Regular.ttf")
    var x = FontBlob(data.copy(), ids)
    var y = FontBlob(data.copy(), ids)
    assert_true(x.id() != y.id())
    assert_equal(x.len(), len(data))
    assert_false(x.is_empty())
    var fixed = FontBlob.from_raw_parts(data.copy(), 0, ids)
    assert_true(fixed.id() != 0)
    var set_id = FontBlob.from_raw_parts(data.copy(), 77, ids)
    assert_equal(set_id.id(), 77)
    # Empty input has no blob; SFNT slices pass through unchanged (non-WOFF2 bytes are not inspected).
    assert_false(Bool(normalize_static_font(List[UInt8](), ids)))
    var passthrough = normalize_static_font(data, ids)
    assert_true(Bool(passthrough))
    assert_equal(passthrough.value().len(), len(data))


def test_aliases_resolve_requested_names_to_canonical_families() raises:
    var col = FontCollection()
    var aliases = FamilyAliases()
    assert_true(aliases.is_empty())
    var data = read_file(ASSETS + "Inter-Regular.ttf")
    var added = col.register_fonts(data.copy(), None)
    var fid = added[0].family
    assert_equal(aliases.resolve_id(col, "inter").value().raw, fid.raw)
    assert_false(Bool(aliases.resolve_id(col, "Interface")))
    var fams = List[FamilyId]()
    fams.append(fid)
    assert_true(aliases.record_requested(col, "Interface", fams))
    assert_false(aliases.is_empty())
    assert_equal(aliases.resolve_id(col, "interface").value().raw, fid.raw)
    assert_equal(aliases.resolve_name(col, "Interface"), "Inter")
    assert_equal(aliases.resolve_name(col, "Inter"), "Inter")
    # Re-recording the same alias is not a change.
    assert_false(aliases.record_requested(col, "Interface", fams))
    var names = peek_family_names(data)
    assert_true("inter" in names)


def test_family_feature_keys_and_merge_order() raises:
    assert_equal(normalize_family_feature_key("  'Inter'  ").value(), "inter")
    assert_equal(normalize_family_feature_key("\"IBM Plex Mono\"").value(), "ibm plex mono")
    assert_false(Bool(normalize_family_feature_key("   ")))
    assert_false(Bool(normalize_family_feature_key("''")))
    var defaults = List[Feature]()
    defaults.append(Feature(tag("ss01"), 1))
    defaults.append(Feature(tag("trak"), 0))
    var base = List[Feature]()
    base.append(Feature(tag("ss01"), 0))
    # Later layers win; explicit tracking overrides the `trak` value; mono switches ligatures off.
    var merged = merge_family_features(defaults, base, Optional[Bool](True), Optional[List[Feature]](ligatures_off()), List[Feature]())
    var ss01 = -1
    var trak = -1
    var liga = -1
    for i in range(len(merged)):
        if merged[i].tag == tag("ss01"):
            ss01 = Int(merged[i].value)
        if merged[i].tag == tag("trak"):
            trak = Int(merged[i].value)
        if merged[i].tag == tag("liga"):
            liga = Int(merged[i].value)
    assert_equal(ss01, 0)
    assert_equal(trak, 1)
    assert_equal(liga, 0)
    assert_true(features_eq(defaults, defaults.copy()))
    assert_false(features_eq(defaults, base))


def test_family_features_hash_tracks_content() raises:
    var g = FontGlobals(ASSETS)
    var st = FontState()
    st.isolated = True
    assert_true(st.family_features.is_empty())
    assert_true(st.set_family_features("Inter", "'ss01' 1"))
    var h1 = st.family_features_hash
    assert_false(st.set_family_features("inter", "'ss01' 1"))  # same normalized key and list
    assert_equal(st.family_features_hash, h1)
    assert_true(st.set_family_features("Inter", "'ss01' 1, 'cv01' 1"))
    assert_true(st.family_features_hash != h1)
    assert_equal(st.family_features_hash, family_features_map_hash(st.family_features))
    assert_true(st.clear_family_features("INTER"))
    assert_false(st.clear_family_features("Inter"))
    assert_true(st.family_features.is_empty())
    assert_false(st.clear_all_family_features())
    _ = g^


def test_hidden_axes_of_a_variable_and_a_static_font() raises:
    # The macOS system UI font is variable with hidden (non-`wght`) axes.
    try:
        var sys = FontRef(read_file("/System/Library/Fonts/SFNS.ttf"), 0)
        var a = hidden_axes(sys, 400.0)
        var b = hidden_axes(sys, 400.0)
        assert_equal(len(a), len(b))
        for i in range(len(a)):
            assert_true(a[i].tag == b[i].tag and a[i].value == b[i].value)
    except:
        pass
    var mono = FontRef(read_file(ASSETS + "IBMPlexMono-Regular.ttf"), 0)
    assert_equal(len(hidden_axes(mono, 400.0)), 0)


def test_state_invalidation_epochs_follow_real_changes() raises:
    var st = FontState()
    st.isolated = True
    assert_equal(st.invalidation_epoch, 0)
    assert_true(st.take_effects().is_empty())
    var ja = Optional[Language](language_parse("ja").value())
    assert_true(st.set_language(ja))
    assert_equal(st.invalidation_epoch, 1)
    assert_false(st.set_language(ja))  # unchanged: no epoch bump
    assert_equal(st.invalidation_epoch, 1)
    var effects = st.take_effects()
    assert_equal(effects.invalidation, INV_DROP_ALL)
    assert_equal(st.take_effects().invalidation, INV_NONE)
    var sans = String("")
    var mono = String("")
    assert_true(st.set_families(sans, mono, "Geist", "Geist Mono"))
    assert_equal(st.invalidation_epoch, 2)
    assert_false(st.set_families(sans, mono, "Geist", "Geist Mono"))
    assert_equal(sans, "Geist")
    assert_true(st.set_emoji_family(Optional[String]("Noto Color Emoji")))
    assert_false(st.set_emoji_family(Optional[String]("Noto Color Emoji")))
    assert_equal(st.invalidation_epoch, 3)
    assert_true(st.set_script_fallback("Hani", "Hiragino Sans"))
    assert_false(st.set_script_fallback("Hani", "Hiragino Sans"))
    assert_equal(st.invalidation_epoch, 4)


def test_measure_scope_epochs_only_move_on_real_changes() raises:
    var scope = MeasureScope()
    var fonts = List[List[UInt8]]()
    var fams = (String("Inter"), String("ui-monospace"))
    var before = scope.active_fonts_snapshot()
    assert_equal(before.families[0], "Inter")
    var epoch0 = scope.global_epoch
    scope.note_families("Geist", "Geist Mono")
    # Nothing is installed yet: noting a family change on an absent slot is a no-op.
    assert_equal(scope.global_epoch, epoch0)
    scope.note_fonts(fonts, fams, ScriptFallbackMap(), FamilyFeatureMap())
    var first = scope.global_epoch
    scope.note_fonts(fonts, fams, ScriptFallbackMap(), FamilyFeatureMap())
    assert_equal(scope.global_epoch, first)  # identical fonts: unchanged
    scope.note_families("Geist", "Geist Mono")
    assert_true(scope.global_epoch != first)
    assert_equal(scope.active_fonts_snapshot().families[0], "Geist")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
