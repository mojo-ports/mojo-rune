# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_icon_source_identity import IconSourceIdentity
from rune_text_types.tt_icon_data import IconCacheKey


def test_static_and_dynamic_sources_compare_within_kind() raises:
    var static_a = IconSourceIdentity.Static(UInt(77))
    var static_same = IconSourceIdentity.Static(UInt(77))
    var static_other = IconSourceIdentity.Static(UInt(78))
    var dynamic_a = IconSourceIdentity.Dynamic(UInt64(9))
    var dynamic_same = IconSourceIdentity.Dynamic(UInt64(9))
    var dynamic_other = IconSourceIdentity.Dynamic(UInt64(10))
    assert_true(static_a.same_identity(static_same))
    assert_false(static_a.same_identity(static_other))
    assert_true(dynamic_a.same_identity(dynamic_same))
    assert_false(dynamic_a.same_identity(dynamic_other))
    assert_false(static_a.same_identity(dynamic_a))


def test_source_identity_projects_to_tagged_cache_key() raises:
    match IconSourceIdentity.Static(UInt(77)).cache_key():
        case IconCacheKey.Static(address):
            assert_equal(address, UInt(77))
        case IconCacheKey.Dynamic(_):
            assert_equal(True, False)
    match IconSourceIdentity.Dynamic(UInt64(9)).cache_key():
        case IconCacheKey.Dynamic(generation):
            assert_equal(generation, UInt64(9))
        case IconCacheKey.Static(_):
            assert_equal(True, False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
