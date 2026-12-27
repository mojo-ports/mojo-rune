# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for language resolution, the typing pause machine, non-checkable input short-circuits, hunspell
parity, UAX #29 word splitting and `learn`.

Not ported (their subjects are not part of this port): the web dictionary store / module machine / wire
codec tests (browser `spell.wasm`), the gauge tests (`procwatch`) and the worker batch/inbox tests
(checker thread). `learn_trims_bumps_generation...` is adapted to the single-threaded caches.
"""

from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_core.machine import Attempt, Seq
from rune_spell.spell_hunspell import checked, misspelled, misspelled_with
from rune_spell.spell_lib import PLATFORM_NONE, Spell, language_name
from rune_spell.spell_pause import Effect, Event, PAUSE, Pause, Watch, step
from rune_spell.spell_tags import active_dict_indices, default_languages, resolve_languages
from rune_spell.tests.spell_test_util import (
    ConstPred,
    DictPred,
    EqPred,
    assert_no_int,
    assert_opt_int,
    assert_strs,
    bytes_of,
    parse_ok,
    strs,
    words_at,
)
from rune_spell.spell_util import ByteRange, has_checkable_word, is_checkable_token
from rune_hunspell.hunspell_lib import Dictionary
from rune_unicode.word import split_word_bound_indices


def test_regional_variants_and_underscores_match_available_dictionaries() raises:
    # de-AT should fall back to de-DE when de is not listed
    assert_strs(default_languages(strs("de-DE", "en-US"), strs("de-AT")), strs("de-DE", "en-US"))
    # en-AU should fall back to en-GB when only en-GB is available
    assert_strs(default_languages(strs("en-GB"), strs("en-AU")), strs("en-GB"))
    # underscore separator should match hyphenated dictionary
    assert_strs(default_languages(strs("en-US"), strs("en_US")), strs("en-US"))
    # en-US fallback should match case/underscore variants and preserve the dictionary's own tag
    assert_strs(default_languages(strs("en_US", "fr-FR"), strs("fr-CA")), strs("fr-FR", "en_US"))


def test_exact_and_bare_matches_win_over_regional_fallback() raises:
    assert_strs(default_languages(strs("de-DE", "de", "de-AT"), strs("de-AT")), strs("de-AT"))
    # bare base tag wins over another regional variant
    assert_strs(default_languages(strs("de-DE", "de"), strs("de-AT")), strs("de"))


def test_prefix_similar_language_tags_do_not_cross_match() raises:
    # es must not match est-EE by prefix
    assert_strs(default_languages(strs("est-EE", "en-US"), strs("es-MX")), strs("en-US"))
    # en must not match eng-GB by prefix
    assert_equal(len(default_languages(strs("eng-GB"), strs("en-AU"))), 0)


def test_chosen_languages_match_case_underscores_and_regional_variants() raises:
    assert_strs(
        resolve_languages(strs("en-US", "de-DE"), strs("en_us", "de-AT"), strs("fr-FR")), strs("en-US", "de-DE")
    )
    # explicit selection keeps multiple regional variants of the same language
    assert_strs(
        resolve_languages(strs("en-GB", "en-US"), strs("en-GB", "en-US"), strs()), strs("en-GB", "en-US")
    )
    # unmatched chosen list falls back to preferred languages
    assert_strs(resolve_languages(strs("en-US"), strs("fr-FR"), strs("en-AU")), strs("en-US"))


def test_active_dicts_excludes_deselected_loaded_dictionaries() raises:
    var loaded = strs("en-US", "de-DE")  # their payloads are 1 and 2
    var a = active_dict_indices(loaded, strs("en-US"))
    assert_equal(len(a), 1)
    assert_equal(a[0], 0)
    var b = active_dict_indices(loaded, strs("de_de"))
    assert_equal(len(b), 1)
    assert_equal(b[0], 1)
    var c = active_dict_indices(loaded, strs("en-US", "de-DE"))
    assert_equal(len(c), 2)
    assert_equal(c[0], 0)
    assert_equal(c[1], 1)
    assert_equal(len(active_dict_indices(loaded, strs("fr-FR"))), 0)


def test_dialect_names_normalize_case_and_underscores() raises:
    assert_equal(language_name("en_US"), "American English")
    assert_equal(language_name("en-au"), "Australian English")


def test_pause_typing_schedules_one_wake_and_settles_at_deadline() raises:
    var s = Spell(PLATFORM_NONE)
    var watch = Watch()
    # Newly focused field starts settled with no wake.
    assert_no_int(s.observe(watch, "field", "hello", 5, 5, 1.0))
    var t0 = s.tick(watch, 1.0)
    assert_false(Bool(t0.wake))
    assert_false(t0.redraw)

    # Typing a character hides the caret's word and schedules a wake at now + PAUSE.
    assert_opt_int(s.observe(watch, "field", "hellx", 5, 5, 2.0), 5)
    # A repaint with identical text and caret before tick must keep the pending wake intact.
    assert_opt_int(s.observe(watch, "field", "hellx", 5, 5, 2.1), 5)
    var t1 = s.tick(watch, 2.1)
    assert_true(Bool(t1.wake))
    assert_equal(t1.wake.value(), 2.0 + PAUSE)
    assert_false(t1.redraw)

    # Before the deadline, the pause stays active with no extra wake and no redraw.
    var t2 = s.tick(watch, 2.5)
    assert_false(Bool(t2.wake))
    assert_false(t2.redraw)
    assert_opt_int(s.observe(watch, "field", "hellx", 5, 5, 2.5), 5)

    # Extending the pause by typing again moves the deadline forward.
    assert_opt_int(s.observe(watch, "field", "hellxx", 6, 6, 2.6), 6)
    var t3 = s.tick(watch, 2.6)
    assert_equal(t3.wake.value(), 2.6 + PAUSE)
    assert_false(t3.redraw)
    var t4 = s.tick(watch, 3.0)
    assert_false(Bool(t4.wake))
    assert_false(t4.redraw)
    assert_opt_int(s.observe(watch, "field", "hellxx", 6, 6, 3.0), 6)

    # At the new deadline, the pause settles and requests one redraw.
    var t5 = s.tick(watch, 2.6 + PAUSE)
    assert_false(Bool(t5.wake))
    assert_true(t5.redraw)
    assert_no_int(s.observe(watch, "field", "hellxx", 6, 6, 4.0))
    var t6 = s.tick(watch, 4.0)
    assert_false(Bool(t6.wake))
    assert_false(t6.redraw)


def test_pause_selection_and_field_switch_stay_settled() raises:
    var s = Spell(PLATFORM_NONE)
    var watch = Watch()
    assert_no_int(s.observe(watch, "a", "teh", 3, 3, 1.0))
    assert_opt_int(s.observe(watch, "a", "tehh", 4, 4, 1.5), 4)
    # Switching to another field resets the watch to settled with no carried-over wake.
    assert_no_int(s.observe(watch, "b", "other", 5, 5, 1.6))
    var t = s.tick(watch, 1.6)
    assert_false(Bool(t.wake))
    assert_false(t.redraw)

    # A non-empty selection after typing does not hide a caret word.
    assert_no_int(s.observe(watch, "b", "other!", 1, 6, 2.0))


def test_pause_caret_moved_clears_pending_wake_and_stale_attempt_is_ignored() raises:
    var s = Spell(PLATFORM_NONE)
    # Typing schedules a wake, then CaretMoved cancels the pause before tick runs; tick must NOT return
    # the stale scheduled wake.
    var watch = Watch()
    assert_no_int(s.observe(watch, "field", "teh", 3, 3, 1.0))
    assert_opt_int(s.observe(watch, "field", "tehh", 4, 4, 2.0), 4)
    assert_equal(watch.wake.value(), 2.0 + PAUSE)

    # Caret moves without typing -> settles immediately and clears the pending wake.
    assert_no_int(s.observe(watch, "field", "tehh", 1, 1, 2.1))
    assert_false(Bool(watch.wake))
    var a = s.tick(watch, 2.1)
    assert_false(Bool(a.wake) or a.redraw)
    var b = s.tick(watch, 3.5)
    assert_false(Bool(b.wake) or b.redraw)

    # Already-due typing pause settles directly on tick without handing out an expired wake.
    assert_opt_int(s.observe(watch, "field", "tehhh", 5, 5, 4.0), 5)
    var c = s.tick(watch, 5.5)
    assert_false(Bool(c.wake))
    assert_true(c.redraw)
    assert_false(Bool(watch.wake))

    # State-machine-level Attempt fencing.
    var seq = Seq()
    var r1 = step(seq, Pause.settled(), Event.typed(3, 1.0))
    assert_equal(r1.effect.kind, 1)
    var a1 = r1.effect.attempt
    assert_equal(r1.effect.at, 1.0 + PAUSE)

    var r2 = step(seq, r1.state, Event.caret_moved())
    assert_true(r2.state == Pause.settled())
    assert_true(r2.effect == Effect.redraw())

    var r3 = step(seq, r2.state, Event.typed(4, 1.5))
    assert_equal(r3.effect.kind, 1)
    var a2 = r3.effect.attempt
    var due2 = r3.effect.at
    assert_true(a1 != a2)
    assert_equal(due2, 1.5 + PAUSE)

    # Stale wake from a1 arrives after CaretMoved and even past due2 -> must be ignored.
    var stale = step(seq, r3.state, Event.tick(a1, 10.0))
    assert_true(stale.state == r3.state)
    assert_equal(stale.effect.kind, 0)

    # Matching wake for a2 before due2 stays typing; at due2 settles.
    var early = step(seq, r3.state, Event.tick(a2, due2 - 0.1))
    assert_true(early.state == r3.state)
    assert_equal(early.effect.kind, 0)
    var settled = step(seq, r3.state, Event.tick(a2, due2))
    assert_true(settled.state == Pause.settled())
    assert_true(settled.effect == Effect.redraw())


def test_non_checkable_inputs_short_circuit_without_checker_initialization() raises:
    var s = Spell.system()
    var checked_before = len(s.checked.entries)
    var words_before = len(s.words.known) + len(s.words.lines)

    var skipped = List[String]()
    skipped.append("")
    skipped.append("   \n\t ")
    skipped.append("12345")
    skipped.append("...")
    skipped.append("/")
    skipped.append("@")
    skipped.append("---")
    skipped.append(":)")
    skipped.append("a")
    skipped.append("a b c")
    skipped.append("/h")
    skipped.append("1 + 2 = 3")
    for i in range(len(skipped)):
        assert_false(has_checkable_word(skipped[i]))
        assert_equal(len(s.misspelled(skipped[i])), 0)
        assert_false(Bool(s.misspelled_at(skipped[i], 0)))
        assert_equal(len(s.suggest(skipped[i])), 0)
    assert_true(is_checkable_token("ok"))
    assert_true(is_checkable_token("teh"))
    assert_true(is_checkable_token("don't"))
    assert_true(is_checkable_token("café"))
    assert_true(has_checkable_word("123 hello 456"))
    from rune_spell.spell_lib import words_of

    var ws = words_of("123 hello ... a wrld")
    assert_equal(len(ws), 2)
    assert_equal(ws[0].off, 4)
    assert_equal(ws[0].end, 9)
    assert_equal(ws[1].off, 16)
    assert_equal(ws[1].end, 20)
    assert_false(Bool(s.misspelled_at("hello", 99)))

    s.learn("")
    s.learn("   \t\n ")

    assert_equal(len(s.checked.entries), checked_before)  # non-checkable queries must not populate caches
    assert_equal(len(s.words.known) + len(s.words.lines), words_before)


def test_hunspell_misspelled_with_matches_direct_hunspell_parity() raises:
    var aff = bytes_of("SET UTF-8\nTRY esianrtolcdugmphbyfvkwz'\nSFX S Y 1\nSFX S 0 s .\n")
    var dic = bytes_of("5\nhello\nworld\ncat/S\ndon't\nspelling\n")
    var text = "Hello world, don't miss cats or teh wrld! HTTP camelCase a/b foo_bar a::b 1234"
    var dicts = List[Dictionary]()
    dicts.append(parse_ok(aff, dic))
    var direct = misspelled(dicts^, text)
    var pred = DictPred(parse_ok(aff, dic))
    var via_predicate = misspelled_with(text, pred)
    assert_equal(len(via_predicate), len(direct.found))
    for i in range(len(via_predicate)):
        assert_true(via_predicate[i] == direct.found[i])
    assert_strs(words_at(text, via_predicate), strs("miss", "or", "teh", "wrld"))


def seg_strs(text: String) -> List[String]:
    var segs = split_word_bound_indices(text)
    var outs = List[String]()
    for i in range(len(segs)):
        outs.append(segs[i].text)
    return outs^


def test_uax29_word_bounds_split_cjk_into_single_chars_skipped_by_checked() raises:
    var zh = split_word_bound_indices("中文")
    assert_equal(len(zh), 2)
    assert_equal(zh[0].start, 0)
    assert_equal(zh[0].text, "中")
    assert_equal(zh[1].start, 3)
    assert_equal(zh[1].text, "文")
    for i in range(len(zh)):
        assert_false(checked(zh[i].text))  # single CJK ideograph must be skipped by checked()
    var never = ConstPred(False)
    assert_equal(len(misspelled_with("中文", never)), 0)

    # Mixed Latin + CJK keeps Latin words intact while skipping per-ideograph CJK segments.
    var mixed = "hello中文helo"
    var ms = split_word_bound_indices(mixed)
    assert_equal(len(ms), 4)
    assert_equal(ms[0].start, 0)
    assert_equal(ms[0].text, "hello")
    assert_equal(ms[1].start, 5)
    assert_equal(ms[1].text, "中")
    assert_equal(ms[2].start, 8)
    assert_equal(ms[2].text, "文")
    assert_equal(ms[3].start, 11)
    assert_equal(ms[3].text, "helo")
    var only_hello = EqPred("hello")
    var bad = misspelled_with(mixed, only_hello)
    assert_equal(len(bad), 1)
    assert_equal(bad[0].a, 11)
    assert_equal(bad[0].b, 15)

    # Hiragana and Thai also split per character under pure UAX #29 WB999.
    assert_strs(seg_strs("ひらがな"), strs("ひ", "ら", "が", "な"))
    var never2 = ConstPred(False)
    assert_equal(len(misspelled_with("ひらがな ภาษา", never2)), 0)

    # Apostrophe contractions remain single words.
    assert_strs(seg_strs("don't"), strs("don't"))
    assert_strs(seg_strs("don\u2019t"), strs("don\u2019t"))


def test_learn_trims_bumps_generation_and_resets_stale_caches() raises:
    var s = Spell.system()
    var tguard = s.rev.with_test_misspelled(List[String]())
    var g0 = s.generation()
    var c0 = s.rev.thread_learn_count
    s.learn("")
    s.learn(" \t\n ")
    assert_true(s.generation() == g0 and s.rev.thread_learn_count == c0)

    s.checked.reset(g0)
    var ranges = List[ByteRange]()
    ranges.append(ByteRange(0, 3))
    s.checked.insert(1, ranges^)
    s.words.reset(g0)
    var parts = List[ByteRange]()
    parts.append(ByteRange(0, 6))
    s.words.insert_known("qzword", parts^)

    s.learn("  qzword  ")
    var g1 = s.generation()
    assert_true(g1 > g0 and s.rev.thread_learn_count == c0 + 1)
    assert_equal(len(s.checked.entries), 0)
    assert_true(s.checked.generation > g0 and s.checked.generation <= g1)
    assert_true(s.words.generation == s.checked.generation and len(s.words.known) == 0)
    s.words.take_done(s.generation())
    assert_equal(len(s.words.known), 0)
    s.rev.restore_override(tguard^)


def test_pause_guards_non_finite_timestamps_without_dropping_pending_wake() raises:
    var s = Spell(PLATFORM_NONE)
    var seq = Seq()
    var bads = List[Float64]()
    bads.append(nan[DType.float64]())
    bads.append(inf[DType.float64]())
    bads.append(-inf[DType.float64]())
    for bi in range(len(bads)):
        var bad = bads[bi]
        var r = step(seq, Pause.settled(), Event.typed(2, bad))
        assert_true(r.state == Pause.settled() and r.effect.kind == 0)
        var ty = step(seq, Pause.settled(), Event.typed(2, 1.0))
        assert_equal(ty.effect.kind, 1)
        var attempt = ty.effect.attempt
        var t1 = step(seq, ty.state, Event.tick(attempt, bad))
        assert_true(t1.state == ty.state and t1.effect.kind == 0)
        var t2 = step(seq, ty.state, Event.typed(3, bad))
        assert_true(t2.state == Pause.settled() and t2.effect == Effect.redraw())
    var watch = Watch()
    assert_no_int(s.observe(watch, "f", "teh", 3, 3, 1.0))
    assert_opt_int(s.observe(watch, "f", "tehh", 4, 4, 2.0), 4)
    var expected = 2.0 + PAUSE
    for bi in range(len(bads)):
        var t = s.tick(watch, bads[bi])
        assert_false(Bool(t.wake))
        assert_false(t.redraw)
        assert_equal(watch.wake.value(), expected)
        assert_opt_int(s.observe(watch, "f", "tehh", 4, 4, 2.1), 4)
    var t = s.tick(watch, 2.5)
    assert_equal(t.wake.value(), expected)
    assert_false(t.redraw)
    assert_false(Bool(watch.wake))
    assert_no_int(s.observe(watch, "f", "tehhh", 5, 5, nan[DType.float64]()))
    assert_false(Bool(watch.wake))

    # Non-finite tick surfaces async arrivals without clearing the pending finite wake.
    assert_opt_int(s.observe(watch, "f", "tehhhh", 6, 6, 3.0), 6)
    s.note_async_arrival()
    var n1 = s.tick(watch, nan[DType.float64]())
    assert_false(Bool(n1.wake))
    assert_true(n1.redraw)
    var n2 = s.tick(watch, nan[DType.float64]())
    assert_false(Bool(n2.wake) or n2.redraw)
    s.note_async_arrival()
    var n3 = s.tick(watch, inf[DType.float64]())
    assert_false(Bool(n3.wake))
    assert_true(n3.redraw)
    assert_equal(watch.wake.value(), 3.0 + PAUSE)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
