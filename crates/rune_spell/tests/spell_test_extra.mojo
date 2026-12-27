# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Extra tests with no upstream counterpart: sort.rs, macos.rs pure helpers, revision.rs, and the
`Spell` facade over a Linux backend with synthetic dictionaries."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_spell.spell_lib import PLATFORM_NONE, Spell, sort_names_in
from rune_spell.spell_linux import LinuxBackend
from rune_spell.spell_macos import common_prefix_len, preserved_prefix_ranges, utf16_to_byte_map
from rune_spell.spell_sort import by_cached_str_key
from rune_spell.tests.spell_test_util import TempDir, assert_ranges, assert_strs, bytes_of, contains, strs
from rune_spell.spell_util import ByteRange


def test_sort_is_stable_by_cached_key() raises:
    var items = strs("b1", "a1", "b2", "a2", "c")
    var keys = strs("b", "a", "b", "a", "c")
    by_cached_str_key(items, keys)
    assert_strs(items, strs("a1", "a2", "b1", "b2", "c"))
    var names = strs("Zed", "alpha", "Beta")
    sort_names_in(names, "en")
    assert_strs(names, strs("alpha", "Beta", "Zed"))


def test_macos_pure_helpers() raises:
    var m = utf16_to_byte_map("a\u00e9\U0001F600b")
    assert_equal(len(m), 6)
    assert_equal(m[0], 0)
    assert_equal(m[1], 1)
    assert_equal(m[2], 3)
    assert_equal(m[3], 3)
    assert_equal(m[4], 7)
    assert_equal(m[5], 8)
    assert_equal(common_prefix_len("hello wor", "hello wxr"), 7)
    var last = List[ByteRange]()
    last.append(ByteRange(0, 5))
    last.append(ByteRange(6, 9))
    var kept = preserved_prefix_ranges("helo wor", last, "helo, wor")
    assert_equal(len(kept), 0)
    var l2 = List[ByteRange]()
    l2.append(ByteRange(0, 4))
    var k2 = preserved_prefix_ranges("helo wor", l2, "helo world")
    assert_equal(len(k2), 1)
    var k3 = preserved_prefix_ranges("helo wor", l2, "heloo")
    assert_equal(len(k3), 0)


def test_revision_changes_with_learn_override_and_arrivals() raises:
    var s = Spell(PLATFORM_NONE)
    var r0 = s.revision()
    s.note_async_arrival()
    var r1 = s.revision()
    assert_true(r0 != r1)
    var g = s.rev.with_test_misspelled(strs("teh"))
    assert_true(s.revision() != r1)
    assert_ranges(s.misspelled("the teh ok"), (4, 7))
    s.rev.restore_override(g^)
    s.learn("zzword")
    assert_equal(s.rev.thread_learn_count, 1)


def one(d: String) -> List[String]:
    var l = List[String]()
    l.append(d)
    return l^


def test_spell_facade_over_linux_backend() raises:
    var dir = TempDir("facade")
    dir.write("en_US.aff", bytes_of("SET UTF-8\nTRY esianrtolcdugmphbyfvkwz'\n"))
    dir.write("en_US.dic", bytes_of("3\nhello\nworld\nspelling\n"))
    var s = Spell.with_linux(LinuxBackend.with_dirs(one(dir.path), strs("en-US")))
    assert_strs(s.available_languages(), strs("en-US"))
    var text = "hello wrld\nspelling helo"
    assert_ranges(s.misspelled(text), (6, 10), (20, 24))
    assert_ranges(s.misspelled(text), (6, 10), (20, 24))  # cached answer
    var at = s.misspelled_at(text, 8)
    assert_true(Bool(at))
    assert_equal(at.value().a, 6)
    assert_true(contains(s.suggest("wrld"), "world"))
    s.learn("wrld")
    assert_ranges(s.misspelled(text), (20, 24))
    s.rest()
    assert_ranges(s.misspelled(text), (20, 24))
    dir.cleanup()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
