# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/segmenter/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests of the OS dictionary segmenter (macOS `CFStringTokenizer` live tests), `word_ends`
tailoring, the unavailable-backend fallback (unix_tests.rs) and the Windows load state machine
(`win32_state`, pure logic).

Not ported (reason): `win32_lang_load_table_concurrent_encounter_claims_single_warm` (threads; Mojo
port is single-threaded), the Windows `icu.dll` live module and the Linux `libicuuc` live module (no
such OS here; the Linux backend in segmenter_os.mojo is compile-checked only),
`manifest_omits_*` (read Cargo.toml features), `engine_wraps_spaceless_sea_paragraphs_at_narrow_width`
(needs `TextSystem::layout_blocks_inner`; textlay/ has only the plain LTR layouter)."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite

from rune_text.segmenter import (
    RunSegmenter, words_with_complex_segmenter, complex_script_runs, slice_str,
)
from rune_text.segmenter_os import OsSegmenter, dictionary_words, words_os, word_ends_os
from rune_text.segmenter_win32_state import (
    ComplexLang, LangLoadState, LangLoadEvent, LangLoadEffect, LangLoadTable,
    step_lang_load, LANG_COUNT,
)
from rune_text.tests.analyze_test_util import NoDict


def slices(text: String, ends: List[Int]) raises -> List[String]:
    var out = List[String]()
    var prev = 0
    var b = text.as_bytes()
    for i in range(len(ends)):
        var e = ends[i]
        assert_true(e > prev, "boundaries must be strictly ascending")
        assert_true(e <= len(b))
        assert_true(e == len(b) or (Int(b[e]) & 0xC0) != 0x80, "boundary inside a char")
        out.append(slice_str(text, prev, e))
        prev = e
    return out^


def eq_strs(got: List[String], want: List[String]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(got)):
        assert_equal(got[i], want[i])


def char_count(s: String) -> Int:
    var n = 0
    for _ in s.codepoints():
        n += 1
    return n


def words_default(text: String) -> List[Int]:
    var seg = OsSegmenter(False)
    return words_os(seg, text)


def word_ends_default(text: String) -> List[Int]:
    var seg = OsSegmenter(False)
    return word_ends_os(seg, text)


def test_word_ends_cross_platform_tailoring() raises:
    var text = String("can't foo.bar 1.5 1,000.50 a:b")
    eq_strs(slices(text, word_ends_default(text)), ["can't", " ", "foo", ".", "bar", " ", "1.5", " ", "1,000.50", " ", "a", ":", "b"])
    var emoji = String("\U0001F600\U0001F600 hi")
    eq_strs(slices(emoji, word_ends_default(emoji)), ["\U0001F600", "\U0001F600", " ", "hi"])
    assert_equal(len(word_ends_default("")), 0)
    eq_strs(slices("hello world", words_default("hello world")), ["hello", " ", "world"])


def test_unavailable_backend_falls_back_cleanly_to_rule_based_boundaries() raises:
    var sample = String("Hello ภาษาไทย 123 日本語 world")
    var nd = NoDict()
    var ends = words_with_complex_segmenter(sample, nd)
    eq_strs(slices(sample, ends), ["Hello", " ", "ภาษาไทย", " ", "123", " ", "日本語", " ", "world"])


def test_win32_complex_lang_mapping_and_metadata() raises:
    var codes: List[String] = ["th", "lo", "km", "my", "ja"]
    assert_equal(len(codes), LANG_COUNT)
    for idx in range(5):
        var l = ComplexLang.from_language(codes[idx])
        assert_true(Bool(l))
        assert_equal(l.value().index(), idx)
        assert_equal(l.value().locale(), codes[idx])
        assert_true(l.value().sample().byte_length() > 0)
        assert_true(l.value().task_name().startswith("icu-warm-"))
    var unknown: List[String] = ["", "en", "fr", "zh", "ko", "TH"]
    for i in range(len(unknown)):
        assert_false(Bool(ComplexLang.from_language(unknown[i])))


def test_win32_lang_state_machine_transitions() raises:
    var s = LangLoadState.Unloaded
    assert_true(step_lang_load(s, LangLoadEvent.Encountered) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(s == LangLoadState.Warming)
    assert_true(step_lang_load(s, LangLoadEvent.Encountered) == LangLoadEffect.Fallback)
    assert_true(s == LangLoadState.Warming)
    assert_true(step_lang_load(s, LangLoadEvent.SpawnFailed) == LangLoadEffect.Fallback)
    assert_true(s == LangLoadState.Unloaded)
    assert_true(step_lang_load(s, LangLoadEvent.Encountered) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(step_lang_load(s, LangLoadEvent.WarmSucceeded) == LangLoadEffect.UseIcu)
    assert_true(s == LangLoadState.Ready)
    assert_true(step_lang_load(s, LangLoadEvent.Encountered) == LangLoadEffect.UseIcu)
    assert_true(step_lang_load(s, LangLoadEvent.SpawnFailed) == LangLoadEffect.UseIcu)
    assert_true(s == LangLoadState.Ready)
    assert_true(step_lang_load(s, LangLoadEvent.WarmFailed) == LangLoadEffect.UseIcu)
    assert_true(s == LangLoadState.Ready)
    var u = LangLoadState.Unloaded
    assert_true(step_lang_load(u, LangLoadEvent.Encountered) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(step_lang_load(u, LangLoadEvent.WarmFailed) == LangLoadEffect.Fallback)
    assert_true(u == LangLoadState.Unavailable)
    assert_true(step_lang_load(u, LangLoadEvent.Encountered) == LangLoadEffect.Fallback)
    assert_true(step_lang_load(u, LangLoadEvent.WarmSucceeded) == LangLoadEffect.Fallback)
    assert_true(u == LangLoadState.Unavailable)
    var evs = [LangLoadEvent.SpawnFailed, LangLoadEvent.WarmSucceeded, LangLoadEvent.WarmFailed]
    for i in range(3):
        var idle = LangLoadState.Unloaded
        assert_true(step_lang_load(idle, evs[i]) == LangLoadEffect.Fallback)
        assert_true(idle == LangLoadState.Unloaded)


def test_win32_lang_load_table_is_per_language_and_claims_once() raises:
    var t = LangLoadTable()
    for i in range(5):
        assert_true(t.state(ComplexLang.from_index(i)) == LangLoadState.Unloaded)
    assert_true(t.transition(ComplexLang.Ja, LangLoadEvent.Encountered) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(t.state(ComplexLang.Ja) == LangLoadState.Warming)
    for i in range(4):
        assert_true(t.state(ComplexLang.from_index(i)) == LangLoadState.Unloaded)
    assert_true(t.transition(ComplexLang.Ja, LangLoadEvent.Encountered) == LangLoadEffect.Fallback)
    assert_true(t.transition(ComplexLang.Ja, LangLoadEvent.WarmSucceeded) == LangLoadEffect.UseIcu)
    assert_true(t.state(ComplexLang.Ja) == LangLoadState.Ready)
    assert_true(t.transition(ComplexLang.Ja, LangLoadEvent.Encountered) == LangLoadEffect.UseIcu)
    assert_true(t.transition(ComplexLang.Th, LangLoadEvent.Encountered) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(t.transition(ComplexLang.Th, LangLoadEvent.SpawnFailed) == LangLoadEffect.Fallback)
    assert_true(t.state(ComplexLang.Th) == LangLoadState.Unloaded)
    assert_true(t.transition(ComplexLang.Th, LangLoadEvent.Encountered) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(t.transition(ComplexLang.Th, LangLoadEvent.WarmFailed) == LangLoadEffect.Fallback)
    assert_true(t.state(ComplexLang.Th) == LangLoadState.Unavailable)
    assert_true(t.state(ComplexLang.Ja) == LangLoadState.Ready)
    for i in range(1, 4):
        assert_true(t.state(ComplexLang.from_index(i)) == LangLoadState.Unloaded)


def test_win32_lang_load_table_defers_warm_until_first_frame_presented() raises:
    var ascii_only = LangLoadTable()
    assert_equal(ascii_only.pending_mask(), 0)
    assert_equal(ascii_only.mark_first_frame_presented(), 0)
    assert_equal(ascii_only.mark_first_frame_presented(), 0)
    var t = LangLoadTable()
    assert_true(t.encounter(ComplexLang.Ja) == LangLoadEffect.Fallback)
    assert_true(t.encounter(ComplexLang.Ja) == LangLoadEffect.Fallback)
    assert_true(t.encounter(ComplexLang.Th) == LangLoadEffect.Fallback)
    assert_true(t.state(ComplexLang.Ja) == LangLoadState.Unloaded)
    assert_true(t.state(ComplexLang.Th) == LangLoadState.Unloaded)
    var both = ComplexLang.Ja.bit() | ComplexLang.Th.bit()
    assert_equal(t.pending_mask(), both)
    assert_equal(t.mark_first_frame_presented(), both)
    assert_equal(t.pending_mask(), 0)
    assert_equal(t.mark_first_frame_presented(), 0)
    assert_true(t.encounter(ComplexLang.Ja) == LangLoadEffect.SpawnWarmAndFallback)
    assert_true(t.state(ComplexLang.Ja) == LangLoadState.Warming)
    assert_true(t.state(ComplexLang.Lo) == LangLoadState.Unloaded)
    assert_true(t.transition(ComplexLang.Ja, LangLoadEvent.WarmSucceeded) == LangLoadEffect.UseIcu)
    assert_true(t.encounter(ComplexLang.Ja) == LangLoadEffect.UseIcu)


# ----------------------------------------------------------------------------- macOS live
def assert_dictionary_segments(text: String, label: String) raises:
    var ends = words_default(text)
    var parts = slices(text, ends)
    assert_equal(ends[len(ends) - 1], text.byte_length(), label + ": must end at text.len()")
    assert_true(len(parts) > 1, label + ": expected multi-word dictionary split")
    assert_true(len(parts) < char_count(text), label + ": expected dictionary grouping")


def test_macos_empty_and_ascii_fast_path() raises:
    assert_equal(len(words_default("")), 0)
    assert_equal(len(word_ends_default("")), 0)
    var text = String("can't foo.bar 1.5 v1.2.3 snake_case_name()")
    eq_strs(slices(text, word_ends_default(text)), ["can't", " ", "foo", ".", "bar", " ", "1.5", " ", "v1.2.3", " ", "snake_case_name", "(", ")"])


def test_macos_japanese_and_chinese_word_boundaries() raises:
    var jp = String("xx 日本語 yy")
    var parts = slices(jp, words_default(jp))
    var a = len(parts) == 5 and parts[2] == "日本語"
    var b = len(parts) == 6 and parts[2] == "日本" and parts[3] == "語"
    assert_true(a or b, "unexpected Japanese word split")
    assert_dictionary_segments("私は日本語を話します", "Japanese")
    assert_dictionary_segments("東京大阪名古屋の天気予報", "Japanese CJK+kana")
    assert_dictionary_segments("中文文本测试", "Simplified Chinese")
    assert_dictionary_segments("今天天气真好我们去公园散步", "Simplified Chinese sentence")
    assert_dictionary_segments("繁體中文斷詞測試", "Traditional Chinese")


def test_macos_southeast_asian_word_boundaries() raises:
    assert_dictionary_segments("ภาษาไทยเป็นภาษาประจำชาติของประเทศไทย", "Thai")
    assert_dictionary_segments("ພາສາລາວເປັນພາສາທາງການຂອງປະເທດລາວ", "Lao")
    assert_dictionary_segments("ភាសាខ្មែរជាភាសាផ្លូវការរបស់ប្រទេសកម្ពុជា", "Khmer")
    assert_dictionary_segments("မြန်မာဘာသာစကားသည်မြန်မာနိုင်ငံ၏ရုံးသုံးဘာသာစကားဖြစ်သည်", "Burmese")


def test_macos_surrogate_pairs_interleaved_with_complex_scripts() raises:
    var text = String("\U0001F600日本語\U00020BB7ภาษาไทย\U0001F1EF\U0001F1F5")
    var ends = words_default(text)
    var parts = slices(text, ends)
    assert_equal(ends[len(ends) - 1], text.byte_length())
    assert_equal(parts[0], "\U0001F600")
    var cat = String()
    for i in range(len(parts)):
        cat += parts[i]
    assert_equal(cat, text)


def test_macos_tokenizer_reuse_resets_across_lengths_and_scripts() raises:
    var seg = OsSegmenter(False)
    var long = String()
    for _ in range(8):
        long += "ภาษาไทยเป็นภาษาประจำชาติของประเทศไทย"
    var long_ends = words_os(seg, long)
    assert_equal(long_ends[len(long_ends) - 1], long.byte_length())
    var short = String("ภาษาไทย")
    var short_ends = words_os(seg, short)
    assert_equal(short_ends[len(short_ends) - 1], short.byte_length())
    var samples: List[String] = ["日本語", "ພາສາລາວ", "ភាសាខ្មែរ", "မြန်မာဘာသာ", "中文测试", "ภาษาไทย"]
    for i in range(len(samples)):
        var ends = words_os(seg, samples[i])
        var cat = String()
        var parts = slices(samples[i], ends)
        for k in range(len(parts)):
            cat += parts[k]
        assert_equal(cat, samples[i])
        assert_equal(ends[len(ends) - 1], samples[i].byte_length())


def test_macos_dictionary_words_filters_uax14_no_break_cases() raises:
    var seg = OsSegmenter()
    var out = List[Int]()
    _ = dictionary_words(seg, "\u0E31\u0308", "th", out)
    assert_equal(len(out), 0)
    _ = dictionary_words(seg, "\u17D6\u17D6", "km", out)
    assert_equal(len(out), 0)
    _ = dictionary_words(seg, "", "ja", out)
    assert_equal(len(out), 0)
    var ss: List[String] = ["ภาษาไทยเป็นภาษาประจำชาติ", "ພາສາລາວເປັນພາສາທາງການ", "ភាសាខ្មែរជាភាសាផ្លូវការ", "မြန်မာဘာသာစကားသည်", "私は日本語を話します"]
    var ls: List[String] = ["th", "lo", "km", "my", "ja"]
    for i in range(5):
        out.clear()
        _ = dictionary_words(seg, ss[i], ls[i], out)
        assert_true(len(out) > 0, ls[i] + ": expected interior dictionary breaks")
        for k in range(len(out)):
            assert_true(out[k] > 0 and out[k] < ss[i].byte_length())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
