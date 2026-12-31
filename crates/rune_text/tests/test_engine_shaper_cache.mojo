# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/cache_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_font.be import Tag
from rune_font.sfnt import FontRef
from rune_font.shape_buffer import Feature as FontFeature, ShaperInstance
from rune_text.engine.shaper.cache import (
    AsciiHotCache,
    AsciiHotKeyRef,
    ASCII_HOT_MAX_FEATURES,
    DataKey,
    InstanceKey,
    InstanceKeyRef,
    MetricsKey,
    MetricsKeyRef,
    MetricsValue,
    NormalizedCoords,
    PlanFeature,
    PlanKey,
    PlanKeyRef,
    SmallLru,
    find_instance_slot,
    find_metrics_slot,
    find_plan_slot,
    get_instance,
    lookup_instance_slot,
    resolve_metrics_in,
)
from rune_text_types.engine_types import ByteTag, Feature, Variation

comptime INTER_VARIABLE_PATH = "upstream/src/themes/opencode/assets/fonts/InterVariable.ttf"
comptime INTER_STATIC_PATH = "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"


def _same_coords(left: NormalizedCoords, right: NormalizedCoords) -> Bool:
    if len(left.values) != len(right.values):
        return False
    for i in range(len(left.values)):
        if left.values[i] != right.values[i]:
            return False
    return True


def _resolve_coords(
    font: FontRef, synth: List[Variation], vars: List[Variation]
) -> NormalizedCoords:
    return NormalizedCoords.resolve(font, Span(synth), Span(vars))


def test_small_lru_touch_eviction_replacement_and_clear() raises:
    var cache = SmallLru[DataKey, Int](2)
    var first = DataKey(10, 1)
    var second = DataKey(10, 2)
    var third = DataKey(10, 3)
    var inserted = cache.insert_owned(first, 100)
    assert_equal(inserted[0], 0)
    assert_false(inserted[1])
    _ = cache.insert_owned(second, 200)
    assert_true(cache.take_dirty())
    assert_false(cache.take_dirty())
    var first_slot = cache.lookup(first)
    assert_true(first_slot)
    assert_equal(cache.entries[first_slot.value()].value, 100)
    var third_insert = cache.insert_owned(third, 300)
    assert_equal(third_insert[0], 1)
    assert_true(third_insert[1])
    assert_false(cache.find_slot(second))
    assert_true(cache.find_slot(first))
    var replace_result = cache.insert_or_replace(first, 111)
    assert_equal(replace_result[0], 0)
    assert_true(replace_result[1])
    var replace = replace_result[0]
    assert_equal(cache.entries[replace].value, 111)
    assert_true(cache.take_dirty())
    cache.clear()
    assert_equal(len(cache.entries), 0)
    assert_true(cache.take_dirty())


def test_borrowed_instance_metrics_and_plan_keys_match_owned_entries() raises:
    var coords = List[Int16]()
    coords.append(-2048)
    coords.append(1024)

    var instances = SmallLru[InstanceKey, Int](4)
    var instance_key = InstanceKey(7, 2, coords.copy())
    _ = instances.insert_owned(instance_key^, 30)
    var instance_ref = InstanceKeyRef(7, 2, Span(coords))
    var instance_slot = find_instance_slot(instances, instance_ref)
    assert_true(instance_slot)
    assert_equal(instances.entries[instance_slot.value()].value, 30)
    assert_equal(lookup_instance_slot(instances, instance_ref).value(), 0)
    var other_coords = List[Int16]()
    other_coords.append(-2048)
    other_coords.append(1025)
    assert_false(find_instance_slot(instances, InstanceKeyRef(7, 2, Span(other_coords))))

    var metrics = SmallLru[MetricsKey, Int](4)
    var metric_key = MetricsKey(7, 2, 0x41700000, coords.copy())
    _ = metrics.insert_owned(metric_key^, 42)
    var metric_ref = MetricsKeyRef(7, 2, 0x41700000, Span(coords))
    var metric_slot = find_metrics_slot(metrics, metric_ref)
    assert_true(metric_slot)
    assert_equal(metrics.entries[metric_slot.value()].value, 42)
    assert_false(find_metrics_slot(metrics, MetricsKeyRef(7, 2, 0x41700001, Span(coords))))

    var plan_features = List[PlanFeature]()
    plan_features.append(PlanFeature(Tag.new("kern").to_u32(), 1))
    var plan_key = PlanKey(
        InstanceKey(7, 2, coords.copy()),
        0,
        Tag.new("Latn").to_u32(),
        Optional[String](String("en")),
        plan_features^
    )
    var plans = SmallLru[PlanKey, Int](4)
    _ = plans.insert_owned(plan_key^, 55)
    var font_features = List[FontFeature]()
    font_features.append(FontFeature(Tag.new("kern"), 1, 0, 99))
    var plan_ref = PlanKeyRef(
        InstanceKeyRef(7, 2, Span(coords)),
        0,
        Tag.new("Latn").to_u32(),
        Optional[String](String("en")),
        Span(font_features),
    )
    var plan_slot = find_plan_slot(plans, plan_ref)
    assert_true(plan_slot)
    assert_equal(plans.entries[plan_slot.value()].value, 55)
    var different_features = List[FontFeature]()
    different_features.append(FontFeature(Tag.new("kern"), 0, 0, 99))
    assert_false(
        find_plan_slot(
            plans,
            PlanKeyRef(
                InstanceKeyRef(7, 2, Span(coords)),
                0,
                Tag.new("Latn").to_u32(),
                Optional[String](String("en")),
                Span(different_features),
            ),
        )
    )


def test_ascii_hot_cache_reuses_split_synthesis_and_variation_keys() raises:
    var features = List[Feature]()
    for _ in range(6):
        features.append(Feature(ByteTag(116, 110, 117, 109), 1))
    var synth = List[Variation]()
    synth.append(Variation(ByteTag(119, 103, 104, 116), 600.0))
    var variations = List[Variation]()
    variations.append(Variation(ByteTag(111, 112, 115, 122), 16.0))
    var flat = List[Variation]()
    flat.append(synth[0])
    flat.append(variations[0])

    var split_ref = AsciiHotKeyRef[origin_of(synth), origin_of(variations), origin_of(features)].try_new(
        7, 1, 0x41600000, True, Span(synth), Span(variations), Span(features)
    )
    var flat_ref = AsciiHotKeyRef[origin_of(flat), origin_of(variations), origin_of(features)].try_new(
        7, 1, 0x41600000, True, Span(List[Variation]()), Span(flat), Span(features)
    )
    assert_true(split_ref)
    assert_true(flat_ref)
    var hot = AsciiHotCache()
    hot.insert(split_ref.value(), 2, 5)
    assert_equal(hot.get(flat_ref.value()).value(), (2, 5))
    assert_equal(hot.len(), 1)
    hot.clear()
    assert_equal(hot.len(), 0)
    assert_equal(hot.generation, UInt64(1))


def test_ascii_hot_cache_bounds_and_lru_wrap() raises:
    var vars = List[Variation]()
    var features = List[Feature]()
    for _ in range(ASCII_HOT_MAX_FEATURES + 1):
        features.append(Feature(ByteTag(116, 110, 117, 109), 1))
    var too_many_features = AsciiHotKeyRef[origin_of(vars), origin_of(vars), origin_of(features)].try_new(
        1, 0, 0, False, Span(vars), Span(vars), Span(features)
    )
    assert_false(too_many_features)
    features.clear()
    var hot = AsciiHotCache()
    hot.tick = UInt64(0xFFFFFFFFFFFFFFFD)
    for i in range(16):
        var key = AsciiHotKeyRef[origin_of(vars), origin_of(vars), origin_of(features)].try_new(
            1, 0, UInt32(i), False, Span(vars), Span(vars), Span(features)
        )
        hot.insert(key.value(), 0, i)
    var first = AsciiHotKeyRef[origin_of(vars), origin_of(vars), origin_of(features)].try_new(
        1, 0, 0, False, Span(vars), Span(vars), Span(features)
    )
    var second = AsciiHotKeyRef[origin_of(vars), origin_of(vars), origin_of(features)].try_new(
        1, 0, 1, False, Span(vars), Span(vars), Span(features)
    )
    var newest = AsciiHotKeyRef[origin_of(vars), origin_of(vars), origin_of(features)].try_new(
        1, 0, 99, False, Span(vars), Span(vars), Span(features)
    )
    assert_true(first)
    assert_true(second)
    assert_true(newest)
    assert_true(hot.get(first.value()))
    hot.insert(newest.value(), 0, 99)
    assert_equal(hot.len(), 16)
    assert_false(hot.get(second.value()))
    assert_true(hot.get(first.value()))
    assert_true(hot.get(newest.value()))


def test_instance_and_metrics_cache_creation_and_eviction() raises:
    var coords = NormalizedCoords()
    var instances = SmallLru[InstanceKey, ShaperInstance](2)
    var first_instance = get_instance(instances, 10, 2, coords)
    assert_equal(first_instance[0], 0)
    assert_false(first_instance[1])
    var second_instance = get_instance(instances, 10, 2, coords)
    assert_equal(second_instance[0], 0)
    assert_false(second_instance[1])

    var metrics = SmallLru[MetricsKey, MetricsValue](1)
    var hot = AsciiHotCache()
    var vars = List[Variation]()
    var features = List[Feature]()
    var key = AsciiHotKeyRef[origin_of(vars), origin_of(vars), origin_of(features)].try_new(
        1, 0, 0x41800000, False, Span(vars), Span(vars), Span(features)
    )
    hot.insert(key.value(), 0, 0)
    var no_font = List[UInt8]()
    var first = resolve_metrics_in(metrics, hot, 1, 0, 16.0, coords, no_font)
    assert_equal(first[0], 0)
    assert_true(first[3])
    assert_equal(first[2], 1000.0)
    assert_equal(hot.len(), 1)
    var repeated = resolve_metrics_in(metrics, hot, 1, 0, 16.0, coords, no_font)
    assert_false(repeated[3])
    assert_equal(repeated[0], 0)
    var next_font = List[UInt8]()
    var evicted = resolve_metrics_in(metrics, hot, 2, 0, 16.0, coords, next_font)
    assert_true(evicted[3])
    assert_equal(evicted[0], 0)
    assert_equal(len(metrics.entries), 1)
    assert_equal(hot.len(), 0)


def test_normalized_coords_deduplicate_clamp_and_ignore_static_axes() raises:
    var var_bytes = open(INTER_VARIABLE_PATH, "r").read_bytes()
    var var_font = FontRef(var_bytes^, 0)
    var static_bytes = open(INTER_STATIC_PATH, "r").read_bytes()
    var static_font = FontRef(static_bytes^, 0)

    var none = List[Variation]()
    var opsz11 = List[Variation]()
    opsz11.append(Variation(ByteTag(111, 112, 115, 122), 11.0))
    var opsz14 = List[Variation]()
    opsz14.append(Variation(ByteTag(111, 112, 115, 122), 14.0))
    assert_equal(len(_resolve_coords(var_font, none, opsz11).values), 0)
    assert_equal(len(_resolve_coords(var_font, none, opsz14).values), 0)

    var synth_wght = List[Variation]()
    synth_wght.append(Variation(ByteTag(119, 103, 104, 116), 600.0))
    var wght_opsz11 = _resolve_coords(var_font, synth_wght, opsz11)
    var wght_opsz14 = _resolve_coords(var_font, synth_wght, opsz14)
    assert_true(_same_coords(wght_opsz11, wght_opsz14))
    var opsz18 = List[Variation]()
    opsz18.append(Variation(ByteTag(111, 112, 115, 122), 18.0))
    assert_false(_same_coords(wght_opsz14, _resolve_coords(var_font, synth_wght, opsz18)))

    var duplicate = List[Variation]()
    duplicate.append(Variation(ByteTag(119, 103, 104, 116), 700.0))
    duplicate.append(Variation(ByteTag(119, 103, 104, 116), 500.0))
    var last_wght = List[Variation]()
    last_wght.append(Variation(ByteTag(119, 103, 104, 116), 500.0))
    assert_true(_same_coords(
        _resolve_coords(var_font, none, duplicate),
        _resolve_coords(var_font, none, last_wght),
    ))

    var unknown = List[Variation]()
    unknown.append(Variation(ByteTag(120, 120, 120, 120), 42.0))
    assert_equal(len(_resolve_coords(var_font, none, unknown).values), 0)
    var static_axis = _resolve_coords(static_font, none, opsz18)
    assert_equal(len(static_axis.values), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
