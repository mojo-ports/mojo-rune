# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/ascii_table/mod.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_font.be import Tag
from rune_font.gpos import Direction
from rune_font.sfnt import FontRef
from rune_font.shaper import ShapePlan
from rune_font.otl import FeatureSetting
from rune_text.engine.ascii_table.mod import AsciiShapeTable

comptime FONT_PATH = "upstream/src/crates/rune-text-fonts/assets/Inter-Regular.ttf"


def _read_font(path: String) raises -> List[UInt8]:
    with open(path, "r") as file:
        return file.read_bytes()


def test_ascii_table_build_and_context_guard_are_fail_closed() raises:
    var font = FontRef(_read_font(FONT_PATH), 0)
    var plain_features = List[FeatureSetting]()
    for tag in [
        Tag.new("ccmp"), Tag.new("locl"), Tag.new("liga"), Tag.new("clig"),
        Tag.new("calt"), Tag.new("kern"), Tag.new("mark"), Tag.new("mkmk"),
        Tag.new("rclt"), Tag.new("rlig"), Tag.new("abvm"), Tag.new("blwm"),
        Tag.new("curs"), Tag.new("dist"), Tag.new("rand"), Tag.new("rvrn"),
    ]:
        plain_features.append(FeatureSetting(tag, UInt32(0)))
    var plain_plan = ShapePlan(
        font.copy(), Tag.new("latn"), Direction.Ltr, plain_features,
    )
    var compact_features = List[FeatureSetting]()
    for tag in [Tag.new("kern"), Tag.new("liga"), Tag.new("clig"), Tag.new("calt"), Tag.new("ccmp"), Tag.new("locl"), Tag.new("mark"), Tag.new("mkmk")]:
        compact_features.append(FeatureSetting(tag, UInt32(0)))
    var compact_plan = ShapePlan(font.copy(), Tag.new("latn"), Direction.Ltr, compact_features)
    assert_true(AsciiShapeTable.plan_is_context_free_latin(compact_plan))
    var table = AsciiShapeTable.try_build(font.copy(), plain_plan, UInt64(9))
    assert_true(table)
    assert_true(table.value().context_free)
    assert_true(table.value().heap_bytes() > 0)
    var bytes = String("Safe plain ASCII").as_bytes()
    assert_true(table.value().can_shape_plain_ascii(bytes, 0, len(bytes)))
    assert_true(table.value().can_shape_plain_ascii(bytes, 1, len(bytes)))
    assert_false(table.value().can_shape_plain_ascii(bytes, -1, len(bytes)))
    assert_false(table.value().can_shape_plain_ascii(bytes, 0, len(bytes) + 1))

    var featureful = List[FeatureSetting]()
    featureful.append(FeatureSetting(Tag.new("liga"), UInt32(1)))
    featureful.append(FeatureSetting(Tag.new("kern"), UInt32(1)))
    var featureful_plan = ShapePlan(
        font.copy(), Tag.new("latn"), Direction.Ltr, featureful
    )
    assert_false(AsciiShapeTable.plan_is_context_free_latin(featureful_plan))
    assert_false(AsciiShapeTable.try_build(font.copy(), featureful_plan, UInt64(10)))

    var non_ascii = String("A B").as_bytes()
    assert_false(table.value().can_shape_plain_ascii(non_ascii, 0, len(non_ascii)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
