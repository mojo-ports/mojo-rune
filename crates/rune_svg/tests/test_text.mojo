# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: generic_families_include_ui_variants. Not ported (skipped): the three font-backed tests
# (monospace fixed-pitch selection, variable wght normalisation and render ink, static font borrow),
# which need FontSet, the SFNT validator and the Mojo rune_font shaping API, plus the render path.
from std.testing import TestSuite, assert_true

from rune_svg.text.mod import is_generic_family


def test_generic_families_include_ui_variants() raises:
    var families = List[String]()
    families.append("serif")
    families.append("sans-serif")
    families.append("monospace")
    families.append("cursive")
    families.append("fantasy")
    families.append("system-ui")
    families.append("ui-sans-serif")
    families.append("ui-serif")
    families.append("ui-monospace")
    families.append("ui-rounded")
    families.append("UI-Monospace")
    families.append("UI-SANS-SERIF")
    for family in families:
        assert_true(is_generic_family(family), "expected generic family: " + family)
    assert_true(not is_generic_family("Inter"))
    assert_true(not is_generic_family("IBM Plex Mono"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
