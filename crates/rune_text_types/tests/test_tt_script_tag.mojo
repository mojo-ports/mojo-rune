# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/font_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import Set
from std.hash import hash
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.engine_types import ByteTag
from rune_text_types.tt_locale import Script
from rune_text_types.tt_script_tag import ScriptTag


def test_normalizes_and_validates_ascii() raises:
    var tag = ScriptTag.parse("hEbR")
    assert_true(Bool(tag))
    assert_equal(tag.value().as_bytes(), ByteTag(72, 101, 98, 114))
    assert_false(Bool(ScriptTag.parse("Lat")))
    assert_false(Bool(ScriptTag.parse("Latin")))
    assert_false(Bool(ScriptTag.parse("Lat1")))
    assert_false(Bool(ScriptTag.parse("LéA")))
    assert_false(Bool(ScriptTag.parse("La\x00n")))
    var raw = ByteTag(97, 66, 255, 0)
    assert_equal(ScriptTag.new(raw).to_script().to_bytes(), ByteTag(65, 98, 255, 0))


def test_script_conversion_order_and_hash() raises:
    var mixed = ScriptTag.from_script(Script.from_bytes(ByteTag(108, 65, 84, 78)))
    var canonical = ScriptTag.parse("Latn").value()
    assert_true(mixed == canonical)
    assert_equal(hash(mixed), hash(canonical))
    assert_true(ScriptTag.parse("Arab").value() < mixed)
    assert_true(mixed > ScriptTag.parse("Arab").value())
    assert_true(ScriptTag.new(ByteTag(65, 255, 0, 0)) > ScriptTag.new(ByteTag(65, 127, 255, 255)))
    var tags = Set[ScriptTag]()
    tags.add(mixed)
    assert_true(canonical in tags)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
