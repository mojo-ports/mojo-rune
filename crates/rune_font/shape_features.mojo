# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/features.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_font.be import Tag
from rune_unicode.enums import GeneralCategory
from rune_unicode.lookup import lookup
from rune_font.otl import FeatureSetting, GlyphInfo, LayoutTable, LookupEntry, dedup_lookups

comptime MASK_FRAC: UInt64 = 1
comptime MASK_NUMR: UInt64 = 2
comptime MASK_DNOM: UInt64 = 4


def fraction_mask(tag: Tag) -> UInt64:
    if tag == Tag.new("frac"):
        return MASK_FRAC
    if tag == Tag.new("numr"):
        return MASK_NUMR
    if tag == Tag.new("dnom"):
        return MASK_DNOM
    return 0


def enable_auto_fraction(features: List[FeatureSetting]) -> Bool:
    for feature in features:
        if fraction_mask(feature.tag) != 0:
            return False
    return True


def collect_fraction_lookups(
    table: LayoutTable, script: Tag, languages: List[Tag], coords: List[Int16],
    mut entries: List[LookupEntry],
):
    var lang = table.find_lang_sys_any(script, languages)
    if not lang:
        return
    var system = lang.value()
    var subst = table.resolve_feature_subst(False, None, coords)
    var count = min(Int(system.u16(table.data, 4).or_else(0)), max(0, (system.len() - 6) // 2))
    for i in range(count):
        var index = system.u16(table.data, 6 + 2 * i).value()
        var tag = table.feature_list.u32(table.data, 2 + 6 * Int(index))
        if not tag:
            continue
        var mask = fraction_mask(Tag(tag.value()))
        if mask == 0:
            continue
        var feature = table.feature_table(index, subst)
        if not feature:
            continue
        var f = feature.value()
        var lookups = min(Int(f.u16(table.data, 2).or_else(0)), max(0, (f.len() - 4) // 2))
        for j in range(lookups):
            var lookup = f.u16(table.data, 4 + 2 * j).value()
            if lookup < table.lookup_count:
                entries.append(LookupEntry(lookup, 1, False, 0, mask, 0))
    dedup_lookups(entries)


def is_decimal_number(cp: UInt32) -> Bool:
    return lookup(cp).general_category() == GeneralCategory.DecimalNumber


def apply_fraction_masks(mut glyphs: List[GlyphInfo], is_rtl: Bool):
    var pre = MASK_FRAC | (MASK_DNOM if is_rtl else MASK_NUMR)
    var post = MASK_FRAC | (MASK_NUMR if is_rtl else MASK_DNOM)
    for i in range(len(glyphs)):
        if glyphs[i].codepoint != 0x2044:
            continue
        var start = i
        while start > 0 and is_decimal_number(glyphs[start - 1].codepoint):
            start -= 1
        var end = i + 1
        while end < len(glyphs) and is_decimal_number(glyphs[end].codepoint):
            end += 1
        if start != i and end != i + 1:
            for k in range(start, i):
                glyphs[k].feat_mask |= pre
            glyphs[i].feat_mask |= MASK_FRAC
            for k in range(i + 1, end):
                glyphs[k].feat_mask |= post
