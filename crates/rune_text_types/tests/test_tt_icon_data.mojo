# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import Set
from std.hash import hash
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_icon import Icon
from rune_text_types.tt_icon_data import IconCacheKey, IconData
from rune_text_types.tt_icon_view_box import ViewBox


def test_static_and_borrowed_icon_data_keep_original_bytes() raises:
    var icon = Icon.svg("badge", "<svg viewBox='-4 5 24 12'/>")
    var data = IconData.from_icon(icon)
    assert_equal(String(data.name), "badge")
    assert_equal(Int(data.body.as_bytes().unsafe_ptr()), Int(icon.body.as_bytes().unsafe_ptr()))
    assert_equal(data.view_box().value(), ViewBox(-4, 5, 24, 12))
    var name = String("Étiquette")
    var body = String("<path/>")
    var borrowed = IconData(StringSpan(name), 32, StringSpan(body))
    assert_equal(Int(borrowed.name.as_bytes().unsafe_ptr()), Int(name.as_bytes().unsafe_ptr()))
    assert_equal(borrowed.view_box().value(), ViewBox(0, 0, 32, 32))


def test_cache_identity_domains_and_payloads() raises:
    var static_key = IconCacheKey.Static(UInt.max)
    var dynamic_key = IconCacheKey.Dynamic(UInt64.max)
    assert_false(static_key == dynamic_key)
    assert_equal(hash(dynamic_key), hash(IconCacheKey.Dynamic(UInt64.max)))
    var set = Set[IconCacheKey]()
    set.add(static_key)
    set.add(dynamic_key)
    set.add(IconCacheKey.Dynamic(UInt64.max))
    assert_equal(len(set), 2)
    assert_true(IconCacheKey.Static(UInt.max) in set)
    assert_true(IconCacheKey.Dynamic(UInt64.max) in set)
    assert_false(IconCacheKey.Dynamic(1) in set)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
