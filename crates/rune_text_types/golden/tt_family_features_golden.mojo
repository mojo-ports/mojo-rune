# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_family_features import build_family_feature_map, normalize_feature_list
from rune_text_types.engine_types import ByteTag


def print_tag(tag: ByteTag):
    var value = String()
    for i in range(4):
        value += chr(Int(tag[i]))
    print(value)


def main():
    var pairs: List[Tuple[ByteTag, UInt16]] = [
        (ByteTag(107, 101, 114, 110), UInt16(1)),
        (ByteTag(108, 105, 103, 97), UInt16(0)),
        (ByteTag(107, 101, 114, 110), UInt16(3)),
    ]
    for feature in normalize_feature_list(Span(pairs)):
        print("feature", feature.value)
        print_tag(feature.tag)
    var entries: List[Tuple[String, String]] = [
        ("Zulu", "'kern' 1"),
        ("  \"Noto Sans\" ", "'liga' 0, 'kern' 1"),
        ("zULU", "'kern' 0"),
        ("Noto Sans", ""),
        ("Alpha", "'smcp' 1"),
        ("   ", "'liga' 1"),
    ]
    for family in build_family_feature_map(Span(entries)):
        print("family", family.family, len(family.features))
        for feature in family.features:
            print(feature.value)
            print_tag(feature.tag)
