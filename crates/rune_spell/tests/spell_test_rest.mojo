# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/rest_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rest tests: idle rest drops the caches and the loaded dictionaries and keeps learned words.

Not ported: `checked_only_rest_does_not_initialize_words` (thread-local lazy initialisation),
`run_with_*` and `worker_exits_on_rest_*` (the checker thread; this port has none), and the gauge parts
of `thread_rest_hook_clears_checked_and_words_resets_gauges_and_rechecks` (procwatch).
"""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_spell.spell_lib import Spell
from rune_spell.spell_linux import LinuxBackend
from rune_spell.tests.spell_test_util import TempDir, assert_ranges, assert_strs, bytes_of, strs
from rune_spell.spell_util import ByteRange, hash_str


def one(d: String) -> List[String]:
    var l = List[String]()
    l.append(d)
    return l^


def test_thread_rest_hook_clears_checked_and_words_and_rechecks() raises:
    var dir = TempDir("rest-thread")
    dir.write("en_US.aff", bytes_of("SET UTF-8\nTRY esianrtolcdugmphbyfvkwz'\nSFX S Y 1\nSFX S 0 s .\n"))
    dir.write("en_US.dic", bytes_of("5\nhello\nworld\ncat/S\ndon't\nspelling\n"))
    var s = Spell.with_linux(LinuxBackend.with_dirs(one(dir.path), strs("en-US")))
    var g = s.generation()
    var key = hash_str("hello")
    s.checked.reset(g)
    var r = List[ByteRange]()
    r.append(ByteRange(0, 5))
    s.checked.insert(key, r^)
    # The cached entry answers (a stale marking proves the cache is consulted).
    assert_ranges(s.misspelled("hello"), (0, 5))
    s.words.reset(g)
    var p = List[ByteRange]()
    p.append(ByteRange(0, 5))
    s.words.insert_known("hello", p.copy())
    s.words.insert_line(key, p^)

    s.rest()

    assert_equal(len(s.checked.entries), 0)
    assert_equal(len(s.words.known), 0)
    assert_equal(len(s.words.lines), 0)

    # Next query after rest must not return the stale cached entry.
    assert_equal(len(s.misspelled("hello")), 0)
    assert_true("hello" in s.words.known)
    dir.cleanup()


def test_linux_rest_clear_drops_dicts_and_preserves_learned() raises:
    var dir = TempDir("rest")
    dir.write("en_US.aff", bytes_of("SET UTF-8\nTRY esianrtolcdugmphbyfvkwz'\nSFX S Y 1\nSFX S 0 s .\n"))
    dir.write("en_US.dic", bytes_of("5\nhello\nworld\ncat/S\ndon't\nspelling\n"))
    var backend = LinuxBackend.with_dirs(one(dir.path), strs("en-US"))
    var active = strs("en-US")
    assert_ranges(backend.misspelled(1, active, "hello helo", 1), (6, 10))
    assert_strs(backend.loaded_tags(), strs("en-US"))
    backend.learn("helo")
    backend.rest_clear()
    assert_equal(len(backend.loaded_tags()), 0)  # rest_clear must drop loaded dictionaries
    assert_equal(len(backend.misspelled(1, active, "hello helo", 1)), 0)
    assert_ranges(backend.misspelled(1, active, "hello wrld", 1), (6, 10))
    assert_strs(backend.loaded_tags(), strs("en-US"))
    dir.cleanup()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
