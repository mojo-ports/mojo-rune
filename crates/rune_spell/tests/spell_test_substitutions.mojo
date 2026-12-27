# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/substitutions_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for text-substitution preferences, replacements merging and the test-override guards."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_spell.spell_lib import PLATFORM_NONE, Spell
from rune_spell.spell_substitutions import (
    DefaultItem,
    Quotes,
    Replacement,
    SystemSubstitutionPrefs,
    merge_replacement_pairs,
)


def di(r: String, w: String, on: Bool) -> DefaultItem:
    return DefaultItem(r, w, on)


def rp(r: String, w: String) -> Replacement:
    return Replacement(r, w)


def test_merge_replacement_pairs_respects_disabled_dedup_and_precedence() raises:
    var defaults = List[DefaultItem]()
    defaults.append(di("omw", "On my way!", True))
    defaults.append(di("brb", "Be right back", False))
    defaults.append(di("", "ignored", True))
    defaults.append(di("same", "same", True))
    defaults.append(di("omw", "Duplicate", True))
    var checker = List[Replacement]()
    checker.append(rp("omw", "Older value"))
    checker.append(rp("brb", "Stale enabled"))
    checker.append(rp("ty", "Thank you!"))
    checker.append(rp("noop", "noop"))
    var got = merge_replacement_pairs(defaults, checker)
    assert_equal(len(got), 2)
    assert_true(got[0] == rp("omw", "On my way!"))
    assert_true(got[1] == rp("ty", "Thank you!"))


def test_test_override_guards_restore_previous_state_on_drop() raises:
    var s = Spell(PLATFORM_NONE)
    var before_prefs = s.system_substitution_prefs()
    var all_on = SystemSubstitutionPrefs(True, True, True, True)
    var g = s.subst.with_test_substitution_prefs(all_on)
    assert_true(s.system_substitution_prefs() == all_on)
    s.subst.restore_prefs(g^)
    assert_true(s.system_substitution_prefs() == before_prefs)

    var items = List[Replacement]()
    items.append(rp("omw", "On my way!"))
    var g2 = s.subst.with_test_replacements(items^)
    var got = s.user_replacements()
    assert_equal(len(got), 1)
    assert_true(got[0] == rp("omw", "On my way!"))
    s.subst.restore_replacements(g2^)
    assert_equal(len(s.user_replacements()), 0)

    var quotes = Quotes("\u00AB", "\u00BB", "\u2039", "\u203A")
    var g3 = s.subst.with_test_quotes(quotes)
    var q = s.user_quotes("fr")
    assert_true(Bool(q))
    assert_true(q.value() == quotes)
    s.subst.restore_quotes(g3^)
    assert_false(Bool(s.user_quotes("fr")))


def test_merge_replacement_pairs_preserves_order_and_dedups_checker() raises:
    var defaults = List[DefaultItem]()
    defaults.append(di("z", "Z1", True))
    defaults.append(di("a", "A1", True))
    defaults.append(di("m", "off", False))
    defaults.append(di("a", "A2", True))
    var checker = List[Replacement]()
    checker.append(rp("b", "B1"))
    checker.append(rp("", "empty"))
    checker.append(rp("m", "stale"))
    checker.append(rp("b", "B2"))
    checker.append(rp("c", "C1"))
    checker.append(rp("z", "Z2"))
    var got = merge_replacement_pairs(defaults, checker)
    assert_equal(len(got), 4)
    assert_true(got[0] == rp("z", "Z1"))
    assert_true(got[1] == rp("a", "A1"))
    assert_true(got[2] == rp("b", "B1"))
    assert_true(got[3] == rp("c", "C1"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
