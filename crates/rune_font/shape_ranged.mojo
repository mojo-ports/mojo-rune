# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/features.rs (ranged features) and ot/layout.rs (`collect_lookups` with a `RangedPlan`)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ranged OpenType features: per-glyph mask bit assignment (`RangedPlan`) and lookup collection.

Rust's `usize::MAX` range end is `USIZE_MAX` here (`Int.MAX`). Binary-search cluster partitioning is replaced by an
equivalent linear scan (same glyph set, fewer branches to port).
"""
from rune_font.be import Tag
from rune_font.view import View
from rune_font.otl import (
    FeatureSetting, GlyphInfo, LayoutTable, LookupEntry, CollectState, MAX_COLLECT_LINKS,
    dedup_lookups, resolve_feature_value,
)
from rune_font.shape_features import MASK_FRAC, MASK_NUMR, MASK_DNOM, apply_fraction_masks
from rune_font.hangul_stage import hangul_gsub_feature_stage
from rune_font.indic_stage import indic_gsub_feature_stage
from rune_font.arabic_stage import arabic_gsub_feature_stage
from rune_font.use_stage import is_use_script, use_gsub_feature_stage

comptime USIZE_MAX: Int = 0x7FFFFFFFFFFFFFFF
comptime FIRST_DYNAMIC_BIT: Int = 3
comptime MAX_DYNAMIC_BITS: Int = 64
comptime MAX_INLINE_TAGS: Int = 64
comptime MASK_FRAC_ALL: UInt64 = 7


def _is_indic_script(script: String) -> Bool:
    return (
        script == "deva" or script == "dev2" or script == "dev3"
        or script == "beng" or script == "bng2" or script == "bng3"
        or script == "guru" or script == "gur2" or script == "gur3"
        or script == "gujr" or script == "gjr2" or script == "gjr3"
        or script == "orya" or script == "ory2" or script == "ory3"
        or script == "taml" or script == "tml2" or script == "tml3"
        or script == "telu" or script == "tel2" or script == "tel3"
        or script == "knda" or script == "knd2" or script == "knd3"
        or script == "mlym" or script == "mlm2" or script == "mlm3"
        or script == "sinh"
    )


@fieldwise_init
struct Feature(Copyable, ImplicitlyCopyable):
    """Ranged OpenType feature setting spanning caller-assigned clusters `start..end`."""
    var tag: Tag
    var value: UInt32
    var start: Int
    var end: Int

    @staticmethod
    def new(tag: Tag, value: UInt32) -> Feature:
        return Feature(tag, value, 0, USIZE_MAX)

    @staticmethod
    def with_range(tag: Tag, value: UInt32, start: Int, end: Int) -> Feature:
        return Feature(tag, value, start, end)

    @staticmethod
    def on(tag: Tag) -> Feature:
        return Feature(tag, 1, 0, USIZE_MAX)

    @staticmethod
    def off(tag: Tag) -> Feature:
        return Feature(tag, 0, 0, USIZE_MAX)

    @staticmethod
    def from_setting(setting: FeatureSetting) -> Feature:
        return Feature(setting.tag, setting.value, 0, USIZE_MAX)

    def is_global(self) -> Bool:
        return self.start == 0 and self.end == USIZE_MAX

    def contains_cluster(self, cluster: Int) -> Bool:
        return self.is_global() or (self.start <= cluster and cluster < self.end)

    def to_setting(self) -> FeatureSetting:
        return FeatureSetting(self.tag, self.value)


@fieldwise_init
struct RangedSlot(Copyable, ImplicitlyCopyable):
    var tag: Tag
    var value: UInt32
    var bit: UInt64


@fieldwise_init
struct RangedTagMeta(Copyable, ImplicitlyCopyable):
    var clear_mask: UInt64
    var tag: Tag
    var slot_start: Int
    var slot_end: Int


def _tag(s: StringLiteral) -> Tag:
    return Tag.new(s)


struct RangedPlan(Copyable):
    var slots: List[RangedSlot]
    var ranged_tags: List[Tag]
    var auto_frac: Bool
    var tag_meta: List[RangedTagMeta]
    var default_mask_ltr: UInt64
    var default_mask_rtl: UInt64

    def __init__(out self):
        self.slots = List[RangedSlot]()
        self.ranged_tags = List[Tag]()
        self.auto_frac = False
        self.tag_meta = List[RangedTagMeta]()
        self.default_mask_ltr = 0
        self.default_mask_rtl = 0

    def __init__(out self, features: List[Feature], is_rtl: Bool, enable_auto_frac: Bool):
        """`RangedPlan::build`."""
        self.slots = List[RangedSlot]()
        self.ranged_tags = List[Tag]()
        self.tag_meta = List[RangedTagMeta]()
        self.default_mask_ltr = 0
        self.default_mask_rtl = 0
        for f in features:
            if not f.is_global():
                var seen = False
                for t in self.ranged_tags:
                    if t == f.tag:
                        seen = True
                        break
                if not seen:
                    self.ranged_tags.append(f.tag)
        var next_bit = FIRST_DYNAMIC_BIT
        var no_settings = List[FeatureSetting]()
        for tag in self.ranged_tags:
            var slot_start = len(self.slots)
            var clear_mask: UInt64 = 0
            # `add_value` for the default value, then every feature value for this tag.
            var vals = List[UInt32]()
            vals.append(resolve_feature_value(tag, False, is_rtl, no_settings))
            for f in features:
                if f.tag == tag:
                    vals.append(f.value)
            for val in vals:
                if val == 0 or next_bit >= MAX_DYNAMIC_BITS:
                    continue
                var dup = False
                for k in range(slot_start, len(self.slots)):
                    if self.slots[k].value == val:
                        dup = True
                        break
                if dup:
                    continue
                var bit = UInt64(1) << UInt64(next_bit)
                self.slots.append(RangedSlot(tag, val, bit))
                clear_mask |= bit
                next_bit += 1
            var slot_end = len(self.slots)
            if slot_end > slot_start:
                var ltr_val = resolve_feature_value(tag, False, False, no_settings)
                if ltr_val != 0:
                    for k in range(slot_start, slot_end):
                        if self.slots[k].value == ltr_val:
                            self.default_mask_ltr |= self.slots[k].bit
                            break
                var rtl_val = resolve_feature_value(tag, False, True, no_settings)
                if rtl_val != 0:
                    for k in range(slot_start, slot_end):
                        if self.slots[k].value == rtl_val:
                            self.default_mask_rtl |= self.slots[k].bit
                            break
            self.tag_meta.append(RangedTagMeta(clear_mask, tag, slot_start, slot_end))
        # insertion sort by tag (`sort_unstable_by_key`; tags are unique)
        for i in range(1, len(self.tag_meta)):
            var m = self.tag_meta[i]
            var j = i
            while j > 0 and m.tag < self.tag_meta[j - 1].tag:
                self.tag_meta[j] = self.tag_meta[j - 1]
                j -= 1
            self.tag_meta[j] = m
        var explicit_frac = False
        for f in features:
            if f.tag == _tag("frac") or f.tag == _tag("numr") or f.tag == _tag("dnom"):
                explicit_frac = True
        self.auto_frac = enable_auto_frac and not explicit_frac

    def find_tag_index(self, tag: Tag) -> Int:
        """Index into `tag_meta`, or -1."""
        var lo = 0
        var hi = len(self.tag_meta)
        while lo < hi:
            var mid = (lo + hi) // 2
            if self.tag_meta[mid].tag == tag:
                return mid
            if self.tag_meta[mid].tag < tag:
                lo = mid + 1
            else:
                hi = mid
        return -1

    def slot_bit(self, meta: RangedTagMeta, value: UInt32) -> UInt64:
        if value == 0 or meta.clear_mask == 0:
            return 0
        for k in range(meta.slot_start, meta.slot_end):
            if self.slots[k].value == value:
                return self.slots[k].bit
        return 0

    def is_ranged_tag(self, tag: Tag) -> Bool:
        return self.find_tag_index(tag) >= 0

    def has_ranged(self) -> Bool:
        return len(self.ranged_tags) != 0

    def auto_frac_mask(self, tag: Tag) -> UInt64:
        if not self.auto_frac:
            return 0
        if tag == _tag("frac"):
            return MASK_FRAC
        if tag == _tag("numr"):
            return MASK_NUMR
        if tag == _tag("dnom"):
            return MASK_DNOM
        return 0

    def modes(self, tag: Tag, required: Bool, is_rtl: Bool, features: List[FeatureSetting]) -> List[Tuple[UInt32, UInt64]]:
        """`for_each_mode`: every active `(value, feat_mask)` variant of `tag`."""
        var out = List[Tuple[UInt32, UInt64]]()
        var mi = self.find_tag_index(tag)
        if mi >= 0:
            var meta = self.tag_meta[mi]
            for k in range(meta.slot_start, meta.slot_end):
                out.append((self.slots[k].value, self.slots[k].bit))
            return out^
        var frac_mask = self.auto_frac_mask(tag)
        if frac_mask != 0:
            out.append((UInt32(1), frac_mask))
            return out^
        var value = resolve_feature_value(tag, required, is_rtl, features)
        if value != 0:
            out.append((value, UInt64(0)))
        return out^

    def covers_ranged(self, features: List[Feature]) -> Bool:
        var seen: UInt64 = 0
        for f in features:
            var mi = self.find_tag_index(f.tag)
            if mi >= 0:
                var meta = self.tag_meta[mi]
                if not f.is_global() and mi < MAX_INLINE_TAGS:
                    seen |= UInt64(1) << UInt64(mi)
                if f.value != 0 and self.slot_bit(meta, f.value) == 0:
                    return False
            elif not f.is_global():
                return False
        if len(self.tag_meta) <= MAX_INLINE_TAGS:
            return Int(seen.reduce_bit_count()) == len(self.tag_meta)
        if seen != ~UInt64(0):
            return False
        for k in range(MAX_INLINE_TAGS, len(self.tag_meta)):
            var found = False
            for f in features:
                if not f.is_global() and f.tag == self.tag_meta[k].tag:
                    found = True
                    break
            if not found:
                return False
        return True

    def apply_masks(
        self, mut glyphs: List[GlyphInfo], features: List[Feature], target_rtl: Bool, shaping_rtl: Bool
    ) -> Bool:
        """Applies ranged-feature and `U+2044` fraction bits; `True` when a fraction slash got masks."""
        if len(glyphs) == 0:
            return False
        var base_mask = self.default_mask_rtl if target_rtl else self.default_mask_ltr
        if len(self.slots) == 0 or len(features) == 0:
            for i in range(len(glyphs)):
                glyphs[i].feat_mask = base_mask
            return self.auto_frac and _apply_fraction(glyphs, shaping_rtl)
        var last_global = List[Int](length=MAX_INLINE_TAGS, fill=0)
        var has_remaining = False
        for i in range(len(features)):
            var f = features[i]
            var mi = self.find_tag_index(f.tag)
            if mi < 0:
                continue
            var meta = self.tag_meta[mi]
            if meta.clear_mask == 0:
                continue
            if f.is_global() and mi < MAX_INLINE_TAGS:
                last_global[mi] = i + 1
                base_mask = (base_mask & ~meta.clear_mask) | self.slot_bit(meta, f.value)
            elif f.is_global() or f.start < f.end:
                has_remaining = True
        for i in range(len(glyphs)):
            glyphs[i].feat_mask = base_mask
        if has_remaining:
            for i in range(len(features)):
                var f = features[i]
                if not f.is_global() and f.start >= f.end:
                    continue
                var mi = self.find_tag_index(f.tag)
                if mi < 0:
                    continue
                var meta = self.tag_meta[mi]
                if meta.clear_mask == 0:
                    continue
                if mi < MAX_INLINE_TAGS and (f.is_global() or i < last_global[mi]):
                    continue
                var keep = ~meta.clear_mask
                var set_bit = self.slot_bit(meta, f.value)
                if f.is_global():
                    for k in range(len(glyphs)):
                        glyphs[k].feat_mask = (glyphs[k].feat_mask & keep) | set_bit
                    continue
                for k in range(len(glyphs)):
                    var cluster = Int(glyphs[k].cluster)
                    if f.start <= cluster and cluster < f.end:
                        glyphs[k].feat_mask = (glyphs[k].feat_mask & keep) | set_bit
        return self.auto_frac and _apply_fraction(glyphs, shaping_rtl)


def _apply_fraction(mut glyphs: List[GlyphInfo], is_rtl: Bool) -> Bool:
    """`apply_fraction_masks` returning whether any slash was masked (shape_features.mojo's returns nothing)."""
    var found = False
    for i in range(len(glyphs)):
        if glyphs[i].codepoint == 0x2044:
            found = True
            break
    if not found:
        return False
    var before = List[UInt64]()
    for g in glyphs:
        before.append(g.feat_mask)
    apply_fraction_masks(glyphs, is_rtl)
    for i in range(len(glyphs)):
        if glyphs[i].feat_mask != before[i]:
            return True
    return False


def globals_match(stored: List[FeatureSetting], features: List[Feature]) -> Bool:
    """Last-occurrence-ordered global settings of `features` equal `stored`'s effective settings."""
    var stored_eff = List[FeatureSetting]()
    for i in range(len(stored)):
        var later = False
        for j in range(i + 1, len(stored)):
            if stored[j].tag == stored[i].tag:
                later = True
                break
        if not later:
            stored_eff.append(stored[i])
    var feat_eff = List[FeatureSetting]()
    for i in range(len(features)):
        if not features[i].is_global():
            continue
        var later = False
        for j in range(i + 1, len(features)):
            if features[j].is_global() and features[j].tag == features[i].tag:
                later = True
                break
        if not later:
            feat_eff.append(FeatureSetting(features[i].tag, features[i].value))
    if len(stored_eff) != len(feat_eff):
        return False
    for i in range(len(stored_eff)):
        if stored_eff[i].tag != feat_eff[i].tag or stored_eff[i].value != feat_eff[i].value:
            return False
    return True


def is_tag_enabled_at(base: Bool, tag: Tag, features: List[Feature], cluster: Int) -> Bool:
    var i = len(features) - 1
    while i >= 0:
        if features[i].tag == tag and features[i].contains_cluster(cluster):
            return features[i].value != 0
        i -= 1
    return base


def is_kern_enabled_at(base: Bool, features: List[Feature], cluster: Int) -> Bool:
    return is_tag_enabled_at(base, _tag("kern"), features, cluster)


def collect_lookups_ranged(
    table: LayoutTable,
    script: Tag,
    languages: List[Tag],
    is_rtl: Bool,
    features: List[FeatureSetting],
    ranged: RangedPlan,
    has_var_index: Bool,
    var_index: Optional[UInt32],
    coords: List[Int16],
    staged_use_gsub: Bool,
    mut out: List[LookupEntry],
) -> Bool:
    """`LayoutTable::collect_lookups` with a `RangedPlan` (multiple `(value, feat_mask)` modes per feature)."""
    out.clear()
    var ls = table.find_lang_sys_any(script, languages)
    if not ls:
        return False
    var lang_sys = ls.value()
    var fc = table.feature_list.u16(table.data, 0)
    if not fc:
        return False
    var feature_count = Int(fc.value())
    if feature_count == 0:
        return False
    var seen = List[Bool](length=feature_count, fill=False)
    var subst = table.resolve_feature_subst(has_var_index, var_index, coords)
    var has_kern = False
    var st = CollectState(MAX_COLLECT_LINKS, 4096)
    var staged_use = staged_use_gsub and is_use_script(script.to_string())
    var script_text = script.to_string()
    var staged_hangul = staged_use_gsub and (script_text == "hang" or script_text == "jamo")
    var staged_indic = staged_use_gsub and _is_indic_script(script_text)
    var staged_arabic = staged_use_gsub and (script_text == "arab" or script_text == "syrc")
    var arabic_syriac = script_text == "syrc"

    var req_idx = lang_sys.u16(table.data, 2).or_else(0xFFFF)
    if req_idx != 0xFFFF and Int(req_idx) < feature_count and not seen[Int(req_idx)]:
        seen[Int(req_idx)] = True
        if _add_feature(
            table, req_idx, True, is_rtl, features, ranged, subst, st, out,
            staged_use, staged_hangul, staged_indic, staged_arabic, arabic_syriac,
        ):
            has_kern = True
    var feat_count = Int(lang_sys.u16(table.data, 4).or_else(0))
    var max_feats = (lang_sys.len() - 6) // 2 if lang_sys.len() > 6 else 0
    for i in range(min(feat_count, max_feats)):
        if st.remaining_links == 0:
            break
        var fi = lang_sys.u16(table.data, 6 + i * 2)
        if fi and Int(fi.value()) < feature_count and not seen[Int(fi.value())]:
            seen[Int(fi.value())] = True
            if _add_feature(
                table, fi.value(), False, is_rtl, features, ranged, subst, st, out,
                staged_use, staged_hangul, staged_indic, staged_arabic, arabic_syriac,
            ):
                has_kern = True
    dedup_lookups(out)
    return has_kern


def _add_feature(
    table: LayoutTable,
    feature_idx: UInt16,
    required: Bool,
    is_rtl: Bool,
    features: List[FeatureSetting],
    ranged: RangedPlan,
    subst: Optional[View],
    mut st: CollectState,
    mut out: List[LookupEntry],
    staged_use: Bool,
    staged_hangul: Bool,
    staged_indic: Bool,
    staged_arabic: Bool,
    arabic_syriac: Bool,
) -> Bool:
    var count = table.feature_list.u16(table.data, 0)
    if not count:
        return False
    if st.remaining_links == 0 or feature_idx >= count.value():
        return False
    var raw_tag = table.feature_list.u32(table.data, 2 + Int(feature_idx) * 6)
    if not raw_tag:
        return False
    var tag = Tag(raw_tag.value())
    var stage = UInt8(0)
    var mask = UInt32(0)
    # Upstream `add_staged_feature`: a user value of 0 drops a non-ranged feature.
    var staged = staged_use or staged_hangul or staged_indic or staged_arabic
    var has_user_val = False
    var user_val = UInt32(0)
    for setting in features:
        if setting.tag == tag:
            has_user_val = True
            user_val = setting.value
    if staged and not ranged.is_ranged_tag(tag) and has_user_val and user_val == 0:
        return False
    var no_spec = False
    if staged_indic and tag.to_string() == "rvrn":
        stage = 0
    elif staged_use:
        var stage_info = use_gsub_feature_stage(tag.to_string(), is_rtl)
        if stage_info:
            stage = stage_info.value().stage
            mask = stage_info.value().mask
        else:
            no_spec = True
    elif staged_hangul:
        var stage_info = hangul_gsub_feature_stage(tag.to_string())
        if stage_info:
            stage = stage_info.value().stage
            mask = stage_info.value().mask
        else:
            no_spec = True
    elif staged_arabic:
        var stage_info = arabic_gsub_feature_stage(tag.to_string(), arabic_syriac, is_rtl)
        if stage_info:
            stage = stage_info.value().stage
            mask = stage_info.value().mask
        else:
            no_spec = True
    elif staged_indic:
        var stage_info = indic_gsub_feature_stage(tag.to_string())
        if stage_info:
            stage = stage_info.value().stage
            mask = stage_info.value().mask
        else:
            no_spec = True
    if no_spec:
        # Features without a script stage: user-set or ranged ones run after the script stages
        # (stage 20), a required one at stage 0, auto-fraction ones at stage 20; others are skipped.
        if has_user_val or ranged.is_ranged_tag(tag):
            stage = 20
        elif required:
            stage = 0
        elif ranged.auto_frac_mask(tag) != 0:
            stage = 20
        else:
            return False
    var feat = Optional[View]()
    var feat_loaded = False
    var added_any = False
    var rtlm = _tag("rtlm")
    var modes = ranged.modes(tag, required, is_rtl, features)
    if (staged_use or staged_hangul or staged_indic or staged_arabic) and len(modes) == 0 and not ranged.is_ranged_tag(tag):
        var explicitly_set = False
        for setting in features:
            if setting.tag == tag:
                explicitly_set = True
                break
        if not explicitly_set:
            modes.append((UInt32(1), UInt64(0)))
    for mode in modes:
        if not feat_loaded:
            feat_loaded = True
            if subst:
                feat = table.feature_subst_lookup(subst.value(), feature_idx)
            if not feat:
                feat = table.feature_table(feature_idx, None)
        if not feat:
            continue
        var f = feat.value()
        var take_max = (f.len() - 4) // 2 if f.len() > 4 else 0
        var take = min(Int(f.u16(table.data, 2).or_else(0)), take_max)
        var i = 0
        while i < take and st.remaining_links > 0:
            st.remaining_links -= 1
            var li = f.u16(table.data, 4 + i * 2)
            if li and li.value() < table.lookup_count:
                out.append(LookupEntry(li.value(), mode[0], tag == rtlm, mask, mode[1], stage))
                added_any = True
                if len(out) >= st.next_dedup:
                    dedup_lookups(out)
                    st.next_dedup = max(len(out) * 2, 4096)
            i += 1
    return tag == _tag("kern") and added_any
