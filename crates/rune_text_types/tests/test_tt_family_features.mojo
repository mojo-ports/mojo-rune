# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_family_features import build_family_feature_map, normalize_feature_list


def test_feature_list_keeps_first_order_and_last_value() raises:
    var pairs: List[Tuple[ByteTag, UInt16]] = [
        (ByteTag(107, 101, 114, 110), UInt16(1)),
        (ByteTag(108, 105, 103, 97), UInt16(0)),
        (ByteTag(107, 101, 114, 110), UInt16(3)),
    ]
    var features = normalize_feature_list(Span(pairs))
    assert_equal(len(features), 2)
    assert_equal(features[0].tag, ByteTag(107, 101, 114, 110))
    assert_equal(features[0].value, UInt16(3))
    assert_equal(features[1].tag, ByteTag(108, 105, 103, 97))


def test_family_map_normalizes_overwrites_removes_and_sorts() raises:
    var entries: List[Tuple[String, String]] = [
        ("Zulu", "'kern' 1"),
        ("  \"Noto Sans\" ", "'liga' 0, 'kern' 1"),
        ("zULU", "'kern' 0"),
        ("Noto Sans", ""),
        ("Alpha", "'smcp' 1"),
        ("   ", "'liga' 1"),
    ]
    var map = build_family_feature_map(Span(entries))
    assert_equal(len(map), 2)
    assert_equal(map[0].family, "alpha")
    assert_equal(map[0].features[0].tag, ByteTag(115, 109, 99, 112))
    assert_equal(map[1].family, "zulu")
    assert_equal(map[1].features[0].value, UInt16(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
