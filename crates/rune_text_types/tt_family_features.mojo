# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-family OpenType feature normalization and CSS-backed lookup maps."""
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_css import parse_css_features
from rune_text_types.tt_font_keys import normalize_family_feature_key
from rune_text_types.tt_span import push_feature


@fieldwise_init
struct FamilyFeatures:
    var family: String
    var features: List[Feature]


def normalize_feature_list(entries: Span[Tuple[ByteTag, UInt16], _]) -> List[Feature]:
    """Deduplicates tags in input order, with the later value replacing the earlier one."""
    var result = List[Feature]()
    for entry in entries:
        push_feature(result, entry[0], entry[1])
    return result^


def _key_less(a: String, b: String) -> Bool:
    var aa = a.as_bytes()
    var bb = b.as_bytes()
    var n = min(len(aa), len(bb))
    for i in range(n):
        if aa[i] != bb[i]:
            return aa[i] < bb[i]
    return len(aa) < len(bb)


def build_family_feature_map(entries: Span[Tuple[String, String], _]) -> List[FamilyFeatures]:
    """Normalizes family keys and stores nonempty CSS feature sets in sorted family order."""
    var result = List[FamilyFeatures]()
    for entry in entries:
        var key = normalize_family_feature_key(entry[0])
        if not key:
            continue
        var features = parse_css_features(entry[1])
        var found = -1
        for i in range(len(result)):
            if result[i].family == key.value():
                found = i
                break
        if len(features) == 0:
            if found >= 0:
                _ = result.pop(found)
            continue
        if found >= 0:
            result[found].features = features^
        else:
            var at = 0
            while at < len(result) and _key_less(result[at].family, key.value()):
                at += 1
            result.insert(at, FamilyFeatures(key.value(), features^))
    return result^
