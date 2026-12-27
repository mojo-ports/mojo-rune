# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_font_fallbacks import build_script_map, emoji_family_list, parse_script_families
from rune_text_types.tt_script_tag import ScriptTag
from rune_text_types.engine_types import ByteTag


def test_literal_and_css_emoji_family_inputs() raises:
    assert_equal(emoji_family_list(" Twemoji 17 "), ["Twemoji 17"])
    assert_equal(emoji_family_list("'Twemoji 17'"), ["Twemoji 17"])
    assert_equal(emoji_family_list("serif, Noto Color Emoji, Noto Color Emoji"), ["Noto Color Emoji", "Noto Color Emoji"])
    assert_equal(emoji_family_list("  "), [])


def test_script_family_dedup_and_empty() raises:
    assert_equal(parse_script_families(" A, 'B B', A, serif, , C "), ["A", "B B", "C"])
    assert_equal(parse_script_families("serif"), ["serif"])


def test_build_script_map_merges_and_sorts_tags() raises:
    var entries: List[Tuple[ScriptTag, String]] = [
        (ScriptTag.new(ByteTag(76, 97, 116, 110)), "Latin Fallback, Shared"),
        (ScriptTag.new(ByteTag(65, 114, 97, 98)), "Arabic Fallback"),
        (ScriptTag.new(ByteTag(108, 97, 116, 110)), "Shared, Second"),
    ]
    var map = build_script_map(Span(entries))
    assert_equal(len(map), 2)
    assert_equal(map[0].script.as_bytes(), ByteTag(65, 114, 97, 98))
    assert_equal(map[0].families, ["Arabic Fallback"])
    assert_equal(map[1].script.as_bytes(), ByteTag(76, 97, 116, 110))
    assert_equal(map[1].families, ["Latin Fallback", "Shared", "Second"])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
