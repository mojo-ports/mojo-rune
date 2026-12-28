# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/wgsl.rs (the `include_str!` path).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Checks that each WGSL constant in `rune_fx.wgsl` (CLIP, COMMON, the eight SOURCES shaders) is byte-identical to
# its upstream file `upstream/src/crates/rune-fx/src/shaders/<name>.wgsl`. Run from the repository root.
# Deviation: upstream's `wgsl::*` are `&'static str`; here they are `String` constants, compared by bytes.
# Marker (not ported): upstream's `clip_wgsl_matches_rune` (crates/rune/src/shaders/clip.wgsl) needs the rune crate.

from std.testing import TestSuite, assert_equal, assert_true
from std.pathlib import Path

from rune_fx.wgsl import CLIP, COMMON, GLOW, PULSE, ELECTRIC, FIRE, DISTORT, MOTION, EXTRAS, FILL, sources

comptime SHADER_DIR: String = "upstream/src/crates/rune-fx/src/shaders/"


def _check(name: String, text: String) raises:
    """The upstream file `name` exists and holds exactly `text`, byte for byte."""
    var path = SHADER_DIR + name
    var upstream = Path(path).read_text()
    assert_true(upstream.byte_length() > 0, "empty upstream shader " + path)
    assert_equal(text.byte_length(), upstream.byte_length(), "byte length differs: " + name)
    assert_true(text == upstream, "WGSL text differs from " + path)


def test_clip_matches_upstream() raises:
    _check("clip.wgsl", CLIP)


def test_common_matches_upstream() raises:
    _check("common.wgsl", COMMON)


def test_sources_match_upstream() raises:
    _check("glow.wgsl", GLOW)
    _check("pulse.wgsl", PULSE)
    _check("electric.wgsl", ELECTRIC)
    _check("fire.wgsl", FIRE)
    _check("distort.wgsl", DISTORT)
    _check("motion.wgsl", MOTION)
    _check("extras.wgsl", EXTRAS)
    _check("fill.wgsl", FILL)


def test_sources_table_order_and_text() raises:
    var table = sources()
    var names = List[String]()
    names.append("glow")
    names.append("pulse")
    names.append("electric")
    names.append("fire")
    names.append("distort")
    names.append("motion")
    names.append("extras")
    names.append("fill")
    assert_equal(len(table), 8, "expected the eight rune-fx SOURCES entries")
    for k in range(len(table)):
        assert_equal(table[k].name, names[k])
        _check(names[k] + ".wgsl", table[k].text)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
