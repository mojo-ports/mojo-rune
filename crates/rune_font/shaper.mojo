# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/{shape,shape/cold,buffer,shaper}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_font.be import Tag, GSUB, GPOS, KERN, GVAR, GLYF, LOCA, round_f32_to_i32
from rune_unicode.bidi_data import bidi_mirroring_glyph
from rune_font.cmap import Cmap
from rune_font.context import OuterContext
from rune_unicode.enums import GeneralCategory
from rune_font.gpos import Gpos, Direction
from rune_font.gsub import Gsub, SubEnv, MAX_GSUB_EXPANSION_BASE, MAX_GSUB_EXPANSION_FACTOR, MAX_LOOKUP_OPS, merge_cluster_range
from rune_font.hvar import Hvar
from rune_font.kern import Kern
from rune_font.metrics import Hmtx
from rune_unicode.lookup import lookup
from rune_font.ot_normalize import is_default_ignorable, normalize_missing_glyphs
from rune_font.otl import FeatureSetting, Gdef, GlyphInfo, ItemVariationStore, LookupEntry, resolve_feature_value
from rune_font.sfnt import FontRef
from rune_font.shape_fallback import NullOutlineSink, position_marks_fallback
from rune_font.glyf import GlyphScratch
from rune_font.cff import CffScratch
from rune_font.outline_glyph import outline_glyph
from rune_font.shape_cluster import (
    BufferClusterLevel, enforce_monotone_clusters, flip_rtl_to_native_ltr, is_non_decreasing_clusters,
    merge_grapheme_clusters, resolve_script_tag,
)
from rune_font.shape_ranged import MASK_FRAC_ALL, Feature, RangedPlan, collect_lookups_ranged, is_kern_enabled_at, globals_match
from rune_font.shape_features import apply_fraction_masks, collect_fraction_lookups, enable_auto_fraction
from rune_unicode.utf8 import cp_at, utf8_len
from rune_font.value import resolve_attachments
from rune_font.aat_kerx_glyphinfo import aat_kerx_apply_glyphinfo
from rune_font.aat_kerx_header import parse_aat_kerx_header
from rune_font.aat_morx_header import parse_aat_morx_header
from rune_font.aat_chain_flags import AatFeatureSelection
from rune_font.aat_feature_settings import aat_feature_settings_to_aat_selectors
from rune_font.aat_ranged_feature_detect import aat_has_ranged_feature
from rune_font.use_stage import is_use_script
from rune_font.use_layout_preprocess import preprocess_use_layout_slots
from rune_font.use_syllable import find_use_syllables
from rune_font.use_layout_stages import (
    setup_use_rphf_layout, setup_use_topographical_layout, clear_use_substitution_flags,
    record_use_rphf, record_use_pref, clear_use_syllables,
)
from rune_font.use_reorder_layout import reorder_use_layout_slots_with_broken
from rune_font.hangul_glyphinfo import preprocess_hangul_glyphinfo
from rune_font.indic_layout import indic_script_for_tag, indic_is_v2_tag, indic_preprocess_layout, indic_initial_reorder, indic_final_reorder
from rune_font.indic_stage import INDIC_RPHF_MASK, INDIC_FINAL_STAGE
from rune_font.hebrew_marks import reorder_hebrew_marks
from rune_font.arabic_context import apply_arabic_masks_with_context
from rune_font.aat_select_tables import aat_select_tables
from rune_font.aat_morx_type4_table import aat_morx_type4_table_supported
from rune_font.aat_morx_type0_table import aat_morx_type0_table_supported
from rune_font.aat_morx_type1_table import aat_morx_type1_table_supported
from rune_font.aat_morx_type2_table import aat_morx_type2_table_supported
from rune_font.aat_morx_dispatch import (
    aat_morx_dispatch_supported_with_selectors, aat_morx_apply_dispatch_with_selectors,
    aat_morx_ranged_dispatch_supported, aat_morx_apply_dispatch_ranged,
)

comptime AAT_KERX = Tag.new("kerx")
comptime AAT_ANKR = Tag.new("ankr")
comptime AAT_MORX = Tag.new("morx")
comptime AAT_FEAT = Tag.new("feat")


@fieldwise_init
struct ShapedGlyph(Copyable, ImplicitlyCopyable):
    var gid: UInt16
    var cluster: UInt32
    var x_advance: Float32
    var y_advance: Float32
    var x_offset: Float32
    var y_offset: Float32


def is_variation_selector(cp: UInt32) -> Bool:
    return 0xFE00 <= cp <= 0xFE0F or 0xE0100 <= cp <= 0xE01EF


def populate_glyphs(text: String, cmap: Cmap, is_rtl: Bool) -> List[GlyphInfo]:
    var glyphs = List[GlyphInfo]()
    var bytes = text.as_bytes()
    var i = 0
    while i < len(bytes):
        var cluster = UInt32(i)
        var cp = cp_at(bytes, i)
        i += utf8_len(bytes[i])
        var allow_rtlm = is_rtl
        if is_rtl:
            var mirror = bidi_mirroring_glyph(cp).mirroring_glyph
            if mirror and cmap.map_codepoint(mirror.value()):
                cp = mirror.value()
                allow_rtlm = False
        var gid = cmap.map_codepoint(cp).or_else(0)
        if i < len(bytes) and not is_variation_selector(cp):
            var next = cp_at(bytes, i)
            if is_variation_selector(next):
                var variant = cmap.map_variant(cp, next)
                if variant:
                    if not variant.value().use_default:
                        gid = variant.value().gid
                        i += utf8_len(bytes[i])
                    elif gid != 0:
                        i += utf8_len(bytes[i])
        var glyph = GlyphInfo(gid, cluster)
        glyph.codepoint = cp
        glyph.allow_rtlm = allow_rtlm
        glyphs.append(glyph)
    return glyphs^


def reverse_graphemes(mut glyphs: List[GlyphInfo]):
    var start = 0
    while start < len(glyphs):
        var cp = glyphs[start].codepoint
        var prev_ri = lookup(cp).is_regional_indicator()
        var after_zwj = cp == 0x200D
        var end = start + 1
        while end < len(glyphs):
            cp = glyphs[end].codepoint
            var props = lookup(cp)
            var category = props.general_category()
            if not (
                category == GeneralCategory.NonspacingMark or category == GeneralCategory.EnclosingMark
                or category == GeneralCategory.SpacingMark or cp == 0x200D
                or 0x1F3FB <= cp <= 0x1F3FF or 0xFF9E <= cp <= 0xFF9F
                or 0xE0020 <= cp <= 0xE007F or (prev_ri and props.is_regional_indicator())
                or (after_zwj and props.is_extended_pictographic())
            ):
                break
            prev_ri = False
            after_zwj = cp == 0x200D
            end += 1
        merge_cluster_range(glyphs, start, end)
        for i in range((end - start) // 2):
            var tmp = glyphs[start + i]
            glyphs[start + i] = glyphs[end - 1 - i]
            glyphs[end - 1 - i] = tmp
        start = end
    glyphs.reverse()


def map_ctx_gid(cp: UInt32, cmap: Cmap, is_rtl: Bool, ascii_cmap: List[UInt16] = List[UInt16]()) -> UInt16:
    """`buffer.rs::map_ctx_gid`; `ascii_cmap` is the 128-entry LUT (empty = none)."""
    if not is_rtl and cp < 128 and len(ascii_cmap) == 128:
        return ascii_cmap[Int(cp)]
    if cp > 0x10FFFF or (0xD800 <= cp <= 0xDFFF):
        return cmap.map_codepoint(cp).or_else(0)
    if is_rtl:
        var mirror = bidi_mirroring_glyph(cp).mirroring_glyph
        if mirror:
            var gid = cmap.map_codepoint(mirror.value())
            if gid:
                return gid.value()
    return cmap.map_codepoint(cp).or_else(0)


def build_outer_context(
    pre_rev: List[UInt32], post_fwd: List[UInt32], cmap: Cmap, is_rtl: Bool,
    ascii_cmap: List[UInt16] = List[UInt16](),
) -> OuterContext:
    """Logical-order pre (nearest last) and post (nearest first) context glyph ids (`LazyContext`)."""
    var pre = List[UInt16]()
    var pre_codepoints = List[UInt32]()
    var i = len(pre_rev) - 1
    while i >= 0:
        pre.append(map_ctx_gid(pre_rev[i], cmap, is_rtl, ascii_cmap))
        pre_codepoints.append(pre_rev[i])
        i -= 1
    var post = List[UInt16]()
    var post_codepoints = List[UInt32]()
    for cp in post_fwd:
        post.append(map_ctx_gid(cp, cmap, is_rtl, ascii_cmap))
        post_codepoints.append(cp)
    return OuterContext(pre^, post^, pre_codepoints^, post_codepoints^)


def populate_glyphs_chars(
    chars: List[UInt32], clusters: List[UInt32], cmap: Cmap, is_rtl: Bool,
    ascii_cmap: List[UInt16] = List[UInt16](),
) -> List[GlyphInfo]:
    """`buffer.rs::populate_glyphs` over caller-supplied `(char, cluster)` pairs."""
    var glyphs = List[GlyphInfo]()
    var i = 0
    while i < len(chars):
        var cluster = clusters[i]
        var cp = chars[i]
        i += 1
        var allow_rtlm = is_rtl
        var gid: UInt16
        if not is_rtl and cp < 128 and len(ascii_cmap) == 128:
            allow_rtlm = False
            gid = ascii_cmap[Int(cp)]
        else:
            if is_rtl:
                var mirror = bidi_mirroring_glyph(cp).mirroring_glyph
                if mirror and cmap.map_codepoint(mirror.value()):
                    cp = mirror.value()
                    allow_rtlm = False
            gid = cmap.map_codepoint(cp).or_else(0)
        if i < len(chars) and not is_variation_selector(cp):
            var next = chars[i]
            if is_variation_selector(next):
                var variant = cmap.map_variant(cp, next)
                if variant:
                    if not variant.value().use_default:
                        gid = variant.value().gid
                        i += 1
                    elif gid != 0:
                        i += 1
        var glyph = GlyphInfo(gid, cluster)
        glyph.codepoint = cp
        glyph.allow_rtlm = allow_rtlm
        glyphs.append(glyph)
    return glyphs^


def apply_gvar_glyph_advances(font: FontRef, coords: List[Int16], mut glyphs: List[GlyphInfo]) raises:
    """`glyf.rs::apply_gvar_glyph_advances`: phantom-point-varied advances when `HVAR` is absent."""
    var num_glyphs = Int(font.maxp().num_glyphs)
    var scratch = GlyphScratch()
    var cff_scratch = CffScratch()
    var sink = NullOutlineSink()
    for i in range(len(glyphs)):
        if Int(glyphs[i].gid) < num_glyphs:
            glyphs[i].x_advance = outline_glyph(font, glyphs[i].gid, coords, scratch, cff_scratch, sink).advance_width


struct ShapePlan:
    var cmap: Cmap
    var hmtx: Hmtx
    var gdef: Optional[Gdef]
    var gsub: Optional[Gsub]
    var gpos: Optional[Gpos]
    var kern: Optional[Kern]
    var kerx_data: Optional[List[UInt8]]
    var ankr_data: Optional[List[UInt8]]
    var morx_data: Optional[List[UInt8]]
    var morx_feat_data: List[UInt8]
    var use_kerx: Bool
    var use_morx_type4: Bool
    var use_morx_type0: Bool
    var use_morx_type1: Bool
    var use_morx_type2: Bool
    var use_morx_dispatch: Bool
    var use_morx_selected: Bool
    var morx_selectors: List[AatFeatureSelection]
    var has_ranged_morx_features: Bool
    var gsub_lookups: List[LookupEntry]
    var gpos_lookups: List[LookupEntry]
    var coords: List[Int16]
    var varied: Bool
    var script: Tag
    var direction: Direction
    var ranged: RangedPlan
    var global_features: List[FeatureSetting]
    var kern_enabled: Bool
    var use_legacy_kern: Bool
    var ascii_cmap: List[UInt16]
    var hvar: Optional[Hvar]
    var has_gvar_outlines: Bool

    def __init__(
        out self, font: FontRef, script: Tag, direction: Direction = Direction.Ltr,
        features: List[FeatureSetting] = List[FeatureSetting](),
        languages: List[Tag] = List[Tag](), coords: List[Int16] = List[Int16](),
        raw_features: List[Feature] = List[Feature](),
    ) raises:
        """`features` are the global settings; `raw_features` the full (ranged) list (`ShapePlan::for_shaper`)."""
        self.cmap = font.cmap()
        self.hmtx = font.hmtx()
        self.gdef = font.gdef()
        self.direction = direction
        self.coords = coords.copy()
        self.global_features = features.copy()
        self.ascii_cmap = List[UInt16]()
        self.varied = False
        for coord in coords:
            if coord != 0:
                self.varied = True
                break
        self.hvar = None
        self.has_gvar_outlines = False
        if self.varied:
            self.hvar = font.hvar()
            self.has_gvar_outlines = font.has_table(GVAR) and font.has_table(GLYF) and font.has_table(LOCA)
        self.gsub = None
        self.gpos = None
        self.kern = None
        self.kerx_data = None
        self.ankr_data = None
        self.morx_data = None
        self.use_kerx = False
        self.use_morx_type4 = False
        self.use_morx_type0 = False
        self.use_morx_type1 = False
        self.use_morx_type2 = False
        self.use_morx_dispatch = False
        self.use_morx_selected = False
        self.morx_selectors = List[AatFeatureSelection]()
        self.has_ranged_morx_features = False
        self.gsub_lookups = List[LookupEntry]()
        self.gpos_lookups = List[LookupEntry]()
        var is_rtl = direction == Direction.Rtl
        var feat_bytes = List[UInt8]()
        var feat_table = font.table_data(AAT_FEAT)
        if feat_table:
            feat_bytes = feat_table.value().copy()
        self.morx_selectors = aat_feature_settings_to_aat_selectors(
            Span(self.global_features), Span(feat_bytes),
        )
        var feature_tags = List[String]()
        var feature_is_global = List[Bool]()
        for feature in raw_features:
            feature_tags.append(feature.tag.to_string())
            feature_is_global.append(feature.is_global())
        self.has_ranged_morx_features = aat_has_ranged_feature(feature_tags, feature_is_global)
        var gsub_bytes = font.table_data(GSUB)
        if gsub_bytes:
            self.gsub = Gsub(gsub_bytes.take())
        var gpos_bytes = font.table_data(GPOS)
        if gpos_bytes:
            self.gpos = Gpos(gpos_bytes.take())
        self.kerx_data = font.table_data(AAT_KERX)
        self.ankr_data = font.table_data(AAT_ANKR)
        self.morx_data = font.table_data(AAT_MORX)
        self.morx_feat_data = feat_bytes.copy()
        # Hebrew mark ordering is a script-specific preprocessing step that our AAT executor
        # does not run. Keep dispatch gated while preserving Rust's table selection below.
        var skip_hebrew_aat = script.to_string() == "hebr"
        var valid_morx = False
        if self.morx_data:
            valid_morx = Bool(parse_aat_morx_header(Span(self.morx_data.value())))
            self.use_morx_type4 = aat_morx_type4_table_supported(Span(self.morx_data.value()))
            self.use_morx_type0 = aat_morx_type0_table_supported(Span(self.morx_data.value()), is_rtl)
            self.use_morx_type1 = aat_morx_type1_table_supported(Span(self.morx_data.value()), is_rtl)
            self.use_morx_type2 = aat_morx_type2_table_supported(Span(self.morx_data.value()), is_rtl)
            if self.has_ranged_morx_features:
                self.use_morx_dispatch = not skip_hebrew_aat and aat_morx_ranged_dispatch_supported(
                    Span(self.morx_data.value()), is_rtl,
                )
            else:
                self.use_morx_dispatch = not skip_hebrew_aat and aat_morx_dispatch_supported_with_selectors(
                    Span(self.morx_data.value()), is_rtl, Span(self.morx_selectors),
                )
        var valid_kerx = False
        if self.kerx_data:
            valid_kerx = Bool(parse_aat_kerx_header(Span(self.kerx_data.value())))
        var selected_aat = aat_select_tables(
            valid_morx, valid_kerx,
            Bool(self.gsub), Bool(self.gpos),
        )
        self.use_morx_selected = selected_aat.use_morx
        self.use_kerx = selected_aat.use_kerx
        self.script = resolve_script_tag(self.gsub, self.gpos, script)
        self.ranged = RangedPlan(raw_features, is_rtl, enable_auto_fraction(features))
        if self.gsub and not self.use_morx_selected:
            _ = collect_lookups_ranged(
                self.gsub.value().layout, self.script, languages, is_rtl, features, self.ranged,
                False, None, coords, True, self.gsub_lookups,
            )
        var has_gpos_kern = False
        if self.gpos and not self.use_kerx:
            has_gpos_kern = collect_lookups_ranged(
                self.gpos.value().layout, self.script, languages, is_rtl, features, self.ranged,
                False, None, coords, False, self.gpos_lookups,
            )
        self.kern_enabled = resolve_feature_value(KERN, False, is_rtl, features) != 0
        self.use_legacy_kern = False
        if (self.kern_enabled or self.ranged.is_ranged_tag(KERN)) and not has_gpos_kern and not self.use_kerx:
            self.kern = font.kern()
            self.use_legacy_kern = Bool(self.kern)

    def matches_features(self, features: List[Feature]) -> Bool:
        return self.ranged.covers_ranged(features) and globals_match(self.global_features, features)

    def shape(self, font: FontRef, text: String, scale: Float32 = 1) raises -> List[ShapedGlyph]:
        var rtl = self.direction == Direction.Rtl
        if len(text.as_bytes()) == 0:
            return List[ShapedGlyph]()
        var glyphs = populate_glyphs(text, self.cmap, rtl)
        return self.shape_slots(
            font, glyphs^, BufferClusterLevel.MonotoneCharacters, OuterContext(), List[Feature](), scale,
        )

    def shape_chars(
        self, font: FontRef, chars: List[UInt32], clusters: List[UInt32], level: BufferClusterLevel,
        pre_rev: List[UInt32], post_fwd: List[UInt32], features: List[Feature], scale: Float32 = 1,
    ) raises -> List[ShapedGlyph]:
        """`shape_unicode_into`: caller-assigned clusters, cluster level, pre/post context and ranged features."""
        if len(chars) == 0:
            return List[ShapedGlyph]()
        var rtl = self.direction == Direction.Rtl
        var glyphs = populate_glyphs_chars(chars, clusters, self.cmap, rtl, self.ascii_cmap)
        var outer = OuterContext()
        if len(pre_rev) != 0 or len(post_fwd) != 0:
            outer = build_outer_context(pre_rev, post_fwd, self.cmap, rtl, self.ascii_cmap)
        return self.shape_slots(font, glyphs^, level, outer^, features, scale)

    def shape_slots(
        self, font: FontRef, var glyphs: List[GlyphInfo], level: BufferClusterLevel, var outer: OuterContext,
        features: List[Feature], scale: Float32,
    ) raises -> List[ShapedGlyph]:
        var result = List[ShapedGlyph]()
        var target_rtl = self.direction == Direction.Rtl
        if level == BufferClusterLevel.MonotoneGraphemes:
            merge_grapheme_clusters(glyphs)
        var flipped = flip_rtl_to_native_ltr(self.script, target_rtl, level, glyphs)
        var is_rtl = target_rtl and not flipped
        var input_monotone = not flipped and level.is_monotone() and is_non_decreasing_clusters(glyphs)
        glyphs = normalize_missing_glyphs(
            self.cmap, glyphs, level.is_monotone(), self.script.to_string() == "hebr",
        )
        var has_fraction = self.ranged.apply_masks(glyphs, features, target_rtl, is_rtl)
        var script_text = self.script.to_string()
        if script_text == "hebr":
            var hebrew_scratch = List[GlyphInfo]()
            reorder_hebrew_marks[GlyphInfo](Span(glyphs), hebrew_scratch)
        if (script_text == "arab" or script_text == "syrc") and not self.use_morx_selected:
            var arabic_chars = List[UInt32](capacity=len(glyphs))
            var arabic_masks = List[UInt32](capacity=len(glyphs))
            for glyph in glyphs:
                arabic_chars.append(glyph.codepoint)
                arabic_masks.append(glyph.mask)
            apply_arabic_masks_with_context(
                Span(arabic_chars), Span(outer.pre_codepoints), Span(outer.post_codepoints),
                script_text == "syrc", Span(arabic_masks),
            )
            for i in range(len(glyphs)):
                glyphs[i].mask = arabic_masks[i]
        var is_hangul = (script_text == "hang" or script_text == "jamo") and not self.use_morx_selected
        if is_hangul:
            var max_hangul_len = len(glyphs) * MAX_GSUB_EXPANSION_FACTOR + MAX_GSUB_EXPANSION_BASE
            preprocess_hangul_glyphinfo(self.cmap, glyphs, max_hangul_len)
        if self.use_morx_dispatch and self.morx_data and self.has_ranged_morx_features:
            var effective_features = List[Feature]()
            for setting in self.global_features:
                var found = False
                for feature in features:
                    if feature.is_global() and feature.tag == setting.tag:
                        found = True
                if not found:
                    effective_features.append(Feature.from_setting(setting))
            for feature in features:
                effective_features.append(feature)
            var morx_budget = UInt32(len(glyphs) * 64 + 4096)
            _ = aat_morx_apply_dispatch_ranged(
                Span(self.morx_data.value()), is_rtl, Span(effective_features),
                Span(self.morx_feat_data), glyphs, morx_budget,
            )
        elif self.use_morx_dispatch and self.morx_data:
            var morx_budget = UInt32(len(glyphs) * 64 + 4096)
            _ = aat_morx_apply_dispatch_with_selectors(
                Span(self.morx_data.value()), is_rtl, Span(self.morx_selectors), glyphs, morx_budget,
            )
        var use_complex = is_use_script(self.script.to_string()) and not self.use_morx_selected
        var indic_script = indic_script_for_tag(script_text)
        if use_complex:
            var input_len = len(glyphs)
            var max_len = input_len * MAX_GSUB_EXPANSION_FACTOR + MAX_GSUB_EXPANSION_BASE
            preprocess_use_layout_slots(
                self.script.to_string(), self.cmap, glyphs, max_len,
                outer.pre_codepoints.copy(), outer.post_codepoints.copy(),
            )
            var env = SubEnv(
                glyphs^, max_len, input_len * 1024 + MAX_LOOKUP_OPS,
            )
            env.outer = outer.copy()
            var stage = List[LookupEntry]()
            var has_rphf = False
            var topo_masks = UInt32(0)
            for e in self.gsub_lookups:
                if e.stage == 2:
                    has_rphf = True
                if e.stage == 5:
                    topo_masks |= e.mask & ((1 << 0) | (1 << 1) | (1 << 4) | (1 << 6))
                if (not has_fraction) and e.feat_mask != 0 and (e.feat_mask & ~MASK_FRAC_ALL) == 0:
                    continue
                stage.append(e)
            if self.gsub:
                self.gsub.value().run_stage(stage, 0, 0, self.gdef, env)
            var has_broken = find_use_syllables(Span(env.glyphs))
            setup_use_rphf_layout(env.glyphs, has_rphf)
            setup_use_topographical_layout(env.glyphs, topo_masks)
            if self.gsub:
                self.gsub.value().run_stage(stage, 1, 1, self.gdef, env)
                clear_use_substitution_flags(env.glyphs)
                self.gsub.value().run_stage(stage, 2, 2, self.gdef, env)
                record_use_rphf(env.glyphs, has_rphf)
                clear_use_substitution_flags(env.glyphs)
                self.gsub.value().run_stage(stage, 3, 3, self.gdef, env)
                record_use_pref(env.glyphs)
                self.gsub.value().run_stage(stage, 4, 4, self.gdef, env)
            reorder_use_layout_slots_with_broken(env.glyphs, self.cmap, has_broken, max_len)
            clear_use_syllables(env.glyphs)
            if self.gsub:
                self.gsub.value().run_stage(stage, 5, 5, self.gdef, env)
                self.gsub.value().run_stage(stage, 6, 255, self.gdef, env)
            glyphs = env.glyphs.copy()
        elif indic_script and not self.use_morx_selected:
            var input_len = len(glyphs)
            var max_len = input_len * MAX_GSUB_EXPANSION_FACTOR + MAX_GSUB_EXPANSION_BASE
            indic_preprocess_layout(self.cmap, glyphs, indic_script.value(), max_len)
            var env = SubEnv(glyphs^, max_len, input_len * 1024 + MAX_LOOKUP_OPS)
            env.outer = outer.copy()
            var stage = List[LookupEntry]()
            var has_rphf = False
            for e in self.gsub_lookups:
                if (e.mask & INDIC_RPHF_MASK) != 0:
                    has_rphf = True
                if (not has_fraction) and e.feat_mask != 0 and (e.feat_mask & ~MASK_FRAC_ALL) == 0:
                    continue
                stage.append(e)
            if self.gsub:
                self.gsub.value().run_stage(stage, 0, 0, self.gdef, env)
            indic_initial_reorder(env.glyphs, indic_script.value(), indic_is_v2_tag(script_text))
            if self.gsub:
                self.gsub.value().run_stage(stage, 1, INDIC_FINAL_STAGE - 1, self.gdef, env)
            indic_final_reorder(env.glyphs, indic_script.value(), has_rphf)
            if self.gsub:
                self.gsub.value().run_stage(stage, INDIC_FINAL_STAGE, INDIC_FINAL_STAGE, self.gdef, env)
            for i in range(len(env.glyphs)):
                env.glyphs[i].syllable = 0
            if self.gsub:
                self.gsub.value().run_stage(stage, INDIC_FINAL_STAGE + 1, 255, self.gdef, env)
            glyphs = env.glyphs.copy()
        elif is_hangul:
            if self.gsub:
                var input_len = len(glyphs)
                var max_len = input_len * MAX_GSUB_EXPANSION_FACTOR + MAX_GSUB_EXPANSION_BASE
                var env = SubEnv(glyphs^, max_len, input_len * 1024 + MAX_LOOKUP_OPS)
                env.outer = outer.copy()
                var stage = List[LookupEntry]()
                for e in self.gsub_lookups:
                    if (not has_fraction) and e.feat_mask != 0 and (e.feat_mask & ~MASK_FRAC_ALL) == 0:
                        continue
                    stage.append(e)
                self.gsub.value().run_stage(stage, 0, 0, self.gdef, env)
                self.gsub.value().run_stage(stage, 1, 1, self.gdef, env)
                self.gsub.value().run_stage(stage, 2, 255, self.gdef, env)
                glyphs = env.glyphs.copy()
        elif self.gsub and len(self.gsub_lookups) != 0:
            var input_len = len(glyphs)
            var env = SubEnv(
                glyphs^, input_len * MAX_GSUB_EXPANSION_FACTOR + MAX_GSUB_EXPANSION_BASE,
                input_len * 1024 + MAX_LOOKUP_OPS,
            )
            env.outer = outer.copy()
            var stage = List[LookupEntry]()
            for e in self.gsub_lookups:
                # `run_stage` skips fraction-only lookups when no slash was masked.
                if (not has_fraction) and e.feat_mask != 0 and (e.feat_mask & ~MASK_FRAC_ALL) == 0:
                    continue
                stage.append(e)
            self.gsub.value().run_stage(stage, 0, 255, self.gdef, env)
            glyphs = env.glyphs.copy()
        for i in range(len(glyphs)):
            var glyph = glyphs[i]
            glyphs[i].hidden_ignorable = (
                is_default_ignorable(glyph.codepoint) and not glyph.substituted
                and (glyph.lig_id == 0 or glyph.lig_comp != 0)
                and glyph.gid == self.cmap.map_codepoint(glyph.codepoint).or_else(0)
            )
        if input_monotone:
            enforce_monotone_clusters(glyphs)
        if self.hvar:
            # `cold::fill_hvar_advances`: base advance plus the HVAR delta rounded half away from zero.
            for i in range(len(glyphs)):
                var base = Int64(self.hmtx.advance(glyphs[i].gid).or_else(0))
                var delta = Int64(round_f32_to_i32(self.hvar.value().advance_delta(glyphs[i].gid, self.coords)))
                glyphs[i].x_advance = Float32(Int32(max(min(base + delta, Int64(2147483647)), Int64(-2147483648))))
        else:
            for i in range(len(glyphs)):
                glyphs[i].x_advance = Float32(self.hmtx.advance(glyphs[i].gid).or_else(0))
            if self.varied and self.has_gvar_outlines:
                apply_gvar_glyph_advances(font, self.coords, glyphs)
        if self.gpos and len(self.gpos_lookups) != 0:
            var budget = len(glyphs) * 1024 + MAX_LOOKUP_OPS
            var ivs = Optional[ItemVariationStore]()
            if self.varied and self.gdef:
                ivs = self.gdef.value().item_var_store.copy()
            self.gpos.value().run_lookups(
                self.gpos_lookups, Direction.Rtl if is_rtl else Direction.Ltr,
                self.gdef, outer, ivs, self.coords, glyphs, budget,
            )
        if self.use_kerx and self.kerx_data and len(glyphs) >= 2:
            var enabled_kerx_clusters = List[UInt32]()
            for glyph in glyphs:
                if is_kern_enabled_at(self.kern_enabled, features, Int(glyph.cluster)):
                    enabled_kerx_clusters.append(glyph.cluster)
            var kerx_budget = UInt32(len(glyphs) * 64 + 4096)
            var ankr_bytes = List[UInt8]()
            if self.ankr_data:
                ankr_bytes = self.ankr_data.value().copy()
            aat_kerx_apply_glyphinfo(
                Span(self.kerx_data.value()), Span(ankr_bytes), font, self.coords,
                is_rtl, Span(enabled_kerx_clusters), glyphs, kerx_budget,
            )
        if self.kern and len(glyphs) >= 2:
            var previous = -1
            for i in range(len(glyphs)):
                if not glyphs[i].hidden_ignorable:
                    if (
                        previous >= 0
                        and is_kern_enabled_at(self.kern_enabled, features, Int(glyphs[previous].cluster))
                        and is_kern_enabled_at(self.kern_enabled, features, Int(glyphs[i].cluster))
                    ):
                        glyphs[previous].x_advance += Float32(self.kern.value().pair_value(glyphs[previous].gid, glyphs[i].gid))
                    previous = i
        if not self.gdef and not self.gpos:
            position_marks_fallback(font, self.coords, is_rtl, glyphs)
        for i in range(len(glyphs)):
            if glyphs[i].hidden_ignorable:
                glyphs[i].x_advance = 0
                glyphs[i].y_advance = 0
                glyphs[i].x_offset = 0
        if is_rtl:
            glyphs.reverse()
            for i in range(len(glyphs)):
                glyphs[i].attach_chain = -glyphs[i].attach_chain
        resolve_attachments(glyphs, is_rtl)
        var space = self.cmap.map_codepoint(32).or_else(0)
        for glyph in glyphs:
            if glyph.hidden_ignorable:
                if space != 0 or glyph.gid != 0:
                    result.append(ShapedGlyph(space if space != 0 else glyph.gid, glyph.cluster, 0, 0, 0, 0))
            else:
                result.append(ShapedGlyph(
                    glyph.gid, glyph.cluster, glyph.x_advance * scale, glyph.y_advance * scale,
                    glyph.x_offset * scale, glyph.y_offset * scale,
                ))
        return result^
