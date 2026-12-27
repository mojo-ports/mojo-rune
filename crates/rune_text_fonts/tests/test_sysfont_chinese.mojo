# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/chinese_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_text_fonts.sysfont_chinese import ChineseFallbacks, MAX_CASCADE, MAX_LOCALES, cjk_candidates


@fieldwise_init
struct _System(Copyable):
    var installed: String
    var lookups: Int


def _files_of(mut system: _System, name: String) -> List[String]:
    system.lookups += 1
    if name == system.installed:
        return [name + ".ttc"]
    return []


def _build(mut builds: UInt32) -> List[UInt32]:
    builds += 1
    var fonts = List[UInt32]()
    for i in range(2 * MAX_CASCADE):
        fonts.append(builds + UInt32(i))
    return fonts^


def test_first_available_replacement_is_cached() raises:
    var cache = ChineseFallbacks[UInt32]()
    var system = _System("Heiti SC", 0)
    var simplified = cjk_candidates(".PingFang UI SC", None)
    var result = cache.family(simplified, system, _files_of)
    assert_equal(result.value()[0], "Heiti SC.ttc")
    assert_equal(system.lookups, 2)
    var same = cache.family(cjk_candidates("PingFang SC", String("zh-CN")), system, _files_of)
    assert_equal(same.value()[0], "Heiti SC.ttc")
    assert_equal(system.lookups, 2)

    var traditional = cjk_candidates(".PingFang UI SC", String("zh-Hant"))
    assert_equal(traditional[0], "Heiti TC")
    assert_equal(cache.family(traditional, system, _files_of).value()[0], "Heiti SC.ttc")
    assert_equal(system.lookups, 4)
    assert_equal(cjk_candidates("PingFang MO", String("zh-Hans"))[0], "Heiti TC")


def test_missing_replacement_is_cached_and_preserves_first_resolution() raises:
    var cache = ChineseFallbacks[UInt32]()
    var system = _System("", 0)
    var candidates = cjk_candidates("PingFang SC", None)
    assert_true(cache.is_empty())
    assert_false(Bool(cache.cached_family(candidates)))
    assert_false(Bool(cache.family(candidates, system, _files_of)))
    assert_equal(system.lookups, 3)
    cache.store_family(candidates, List[String](["Late.ttc"]))
    assert_true(Bool(cache.cached_family(candidates)))
    assert_false(Bool(cache.cached_family(candidates).value()))
    assert_false(Bool(cache.family(candidates, system, _files_of)))
    assert_equal(system.lookups, 3)
    assert_false(cache.is_empty())


def test_cascades_are_bounded_and_cache_hits_do_not_change_eviction_order() raises:
    var cache = ChineseFallbacks[UInt32]()
    var builds = UInt32(0)
    assert_equal(len(cache.cascade(None, builds, _build)), MAX_CASCADE)
    assert_equal(cache.cascade(None, builds, _build)[0], 1)
    assert_equal(builds, 1)
    # An empty-string locale has a separate cache entry from an absent locale.
    assert_equal(cache.cascade(String(""), builds, _build)[0], 2)
    for i in range(MAX_LOCALES - 2):
        _ = cache.cascade(String(i), builds, _build)
    assert_equal(builds, UInt32(MAX_LOCALES))
    assert_equal(cache.cascade(None, builds, _build)[0], 1)
    _ = cache.cascade(String("extra"), builds, _build)
    assert_false(Bool(cache.cached_cascade(None)))
    assert_equal(cache.cascade(None, builds, _build)[0], UInt32(MAX_LOCALES + 2))

    var fresh = ChineseFallbacks[UInt32]()
    var empty = List[UInt32]()
    assert_equal(len(fresh.store_cascade(None, empty^)), 0)
    assert_equal(len(fresh.store_cascade(None, [99])), 0)
    assert_false(fresh.is_empty())
    fresh = ChineseFallbacks[UInt32]()
    assert_true(fresh.is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
