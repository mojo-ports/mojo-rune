# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/thai_lao.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Detect OpenType support before choosing the legacy Thai glyph fallback."""

from rune_font.be import Tag
from rune_font.otl import FeatureSetting, LayoutTable, resolve_feature_value
from rune_font.view import View


def _enabled_feature(
    layout: LayoutTable, feature_index: UInt16, total: UInt16,
    target: Tag, required: Bool, features: List[FeatureSetting], subst: Optional[View],
) -> Bool:
    if feature_index >= total:
        return False
    var raw = layout.feature_list.u32(layout.data, 2 + Int(feature_index) * 6)
    if not raw or Tag(raw.value()) != target:
        return False
    if resolve_feature_value(target, required, False, features) == 0:
        return False
    var table = layout.feature_table(feature_index, subst)
    return Bool(table) and table.value().u16(layout.data, 2).or_else(0) > 0


def _layout_has_enabled_feature(
    layout: LayoutTable, script: Tag, language: Optional[Tag],
    features: List[FeatureSetting], coords: List[Int16], target: Tag,
) -> Bool:
    var lang = layout.find_lang_sys(script, language)
    var total = layout.feature_list.u16(layout.data, 0)
    if not lang or not total:
        return False
    var system = lang.value()
    var subst = layout.matching_feature_subst(coords)
    var required = system.u16(layout.data, 2).or_else(0xFFFF)
    if required != 0xFFFF and _enabled_feature(
        layout, required, total.value(), target, True, features, subst
    ):
        return True

    var count = Int(system.u16(layout.data, 4).or_else(0))
    for index in range(min(count, max(0, (system.len() - 6) // 2))):
        var feature = system.u16(layout.data, 6 + index * 2)
        if feature and _enabled_feature(
            layout, feature.value(), total.value(), target, False, features, subst
        ):
            return True
    return False


def has_thai_ot_shaping(
    gsub: Optional[LayoutTable], gpos: Optional[LayoutTable], script: Tag,
    language: Optional[Tag], features: List[FeatureSetting], coords: List[Int16],
) -> Bool:
    """Recognize a Thai GSUB script or any enabled ccmp, mark, or mkmk lookup."""
    if gsub:
        ref layout = gsub.value()
        if layout.has_script(Tag.new("thai")) or _layout_has_enabled_feature(
            layout, script, language, features, coords, Tag.new("ccmp")
        ):
            return True
    if gpos:
        ref layout = gpos.value()
        return _layout_has_enabled_feature(
            layout, script, language, features, coords, Tag.new("mark")
        ) or _layout_has_enabled_feature(
            layout, script, language, features, coords, Tag.new("mkmk")
        )
    return False
