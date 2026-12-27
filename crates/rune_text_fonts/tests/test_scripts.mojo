# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/script_fonts_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_unicode.script import Script as UScript
from rune_unicode.lib import script as uscript_of
from rune_text_fonts.fonts_scripts import ScriptFallbackMap, build_script_map, char_script_tag, script_runs


def e(tag: String, fam: String) -> Tuple[String, String]:
    return (tag, fam)


def test_const_iso15924_table_maps_major_and_recent_scripts() raises:
    var scripts = List[UScript]()
    var tags = List[String]()
    scripts.append(UScript.Common)
    tags.append("Zyyy")
    scripts.append(UScript.Inherited)
    tags.append("Zinh")
    scripts.append(UScript.Unknown)
    tags.append("Zzzz")
    scripts.append(UScript.Latin)
    tags.append("Latn")
    scripts.append(UScript.Arabic)
    tags.append("Arab")
    scripts.append(UScript.Devanagari)
    tags.append("Deva")
    scripts.append(UScript.Han)
    tags.append("Hani")
    scripts.append(UScript.Hiragana)
    tags.append("Hira")
    scripts.append(UScript.Katakana)
    tags.append("Kana")
    scripts.append(UScript.Hangul)
    tags.append("Hang")
    scripts.append(UScript.Thai)
    tags.append("Thai")
    scripts.append(UScript.Myanmar)
    tags.append("Mymr")
    scripts.append(UScript.Khmer)
    tags.append("Khmr")
    scripts.append(UScript.Lao)
    tags.append("Laoo")
    scripts.append(UScript.Cyrillic)
    tags.append("Cyrl")
    scripts.append(UScript.Greek)
    tags.append("Grek")
    scripts.append(UScript.Hebrew)
    tags.append("Hebr")
    scripts.append(UScript.Syriac)
    tags.append("Syrc")
    scripts.append(UScript.Ethiopic)
    tags.append("Ethi")
    scripts.append(UScript.Armenian)
    tags.append("Armn")
    scripts.append(UScript.Bengali)
    tags.append("Beng")
    scripts.append(UScript.Bopomofo)
    tags.append("Bopo")
    scripts.append(UScript.Cherokee)
    tags.append("Cher")
    scripts.append(UScript.Coptic)
    tags.append("Copt")
    scripts.append(UScript.Georgian)
    tags.append("Geor")
    scripts.append(UScript.Gujarati)
    tags.append("Gujr")
    scripts.append(UScript.Gurmukhi)
    tags.append("Guru")
    scripts.append(UScript.Kannada)
    tags.append("Knda")
    scripts.append(UScript.Malayalam)
    tags.append("Mlym")
    scripts.append(UScript.Mongolian)
    tags.append("Mong")
    scripts.append(UScript.Oriya)
    tags.append("Orya")
    scripts.append(UScript.Sinhala)
    tags.append("Sinh")
    scripts.append(UScript.Tamil)
    tags.append("Taml")
    scripts.append(UScript.Telugu)
    tags.append("Telu")
    scripts.append(UScript.Thaana)
    tags.append("Thaa")
    scripts.append(UScript.Tibetan)
    tags.append("Tibt")
    scripts.append(UScript.CanadianAboriginal)
    tags.append("Cans")
    scripts.append(UScript.Yi)
    tags.append("Yiii")
    scripts.append(UScript.Braille)
    tags.append("Brai")
    scripts.append(UScript.MathematicalNotation)
    tags.append("Zmth")
    scripts.append(UScript.Symbols)
    tags.append("Zsym")
    scripts.append(UScript.SymbolsEmoji)
    tags.append("Zsye")
    scripts.append(UScript.BlisSymbols)
    tags.append("Blis")
    scripts.append(UScript.Adlam)
    tags.append("Adlm")
    scripts.append(UScript.Garay)
    tags.append("Gara")
    scripts.append(UScript.Sunuwar)
    tags.append("Sunu")
    scripts.append(UScript.BeriaErfe)
    tags.append("Berf")
    scripts.append(UScript.Sidetic)
    tags.append("Sidt")
    scripts.append(UScript.TaiYo)
    tags.append("Tayo")
    scripts.append(UScript.TolongSiki)
    tags.append("Tols")
    scripts.append(UScript.TraditionalHanWithLatin)
    tags.append("Hntl")
    for i in range(len(scripts)):
        var got = scripts[i].iso15924_tag()
        assert_equal(got, tags[i])
        var b = got.as_bytes()
        assert_true(b[0] >= 65 and b[0] <= 90)
        for k in range(1, 4):
            assert_true(b[k] >= 97 and b[k] <= 122)


def test_unicode_codepoints_map_to_expected_iso15924_tags() raises:
    var cps: List[Int] = [0x41, 0x634, 0x905, 0x6F22, 0x3042, 0x30A2, 0xD55C, 0xE01, 0x1000, 0x1780, 0xE81, 0x42F, 0x3A9, 0x5D0, 0x710, 0x1200]
    var tags: List[String] = [
        "Latn", "Arab", "Deva", "Hani", "Hira", "Kana", "Hang", "Thai", "Mymr", "Khmr", "Laoo", "Cyrl", "Grek", "Hebr", "Syrc", "Ethi"
    ]
    for i in range(len(cps)):
        assert_equal(uscript_of(UInt32(cps[i])).iso15924_tag(), tags[i])


def slices(s: String, m: ScriptFallbackMap) -> List[String]:
    """`"<run>|<tag>"` per run."""
    var out = List[String]()
    var b = s.as_bytes()
    for r in script_runs(s, m):
        out.append(String(unsafe_from_utf8=b[r.start : r.end]) + "|" + r.tag)
    return out^


def l(*xs: String) -> List[String]:
    var o = List[String]()
    for x in xs:
        o.append(x)
    return o^


def test_char_script_tag_and_script_runs_preserve_marks_and_extensions() raises:
    var registered = build_script_map(
        [e("Hebr", "SBL Hebrew"), e("Arab", "Scheherazade New"), e("Deva", "Noto Sans Devanagari"), e("Thai", "Noto Sans Thai")]
    )
    assert_equal(char_script_tag(0x5E9, registered).value(), "Hebr")
    assert_equal(char_script_tag(0x639, registered).value(), "Arab")
    assert_equal(char_script_tag(0x915, registered).value(), "Deva")
    assert_equal(char_script_tag(0xE01, registered).value(), "Thai")
    assert_false(Bool(char_script_tag(0x41, registered)))
    assert_false(Bool(char_script_tag(0x20, registered)))

    var sample = "hi שָׁלוֹם عربي، ภาษาไทย!"
    assert_true(slices(sample, registered) == l("שָׁלוֹם|Hebr", "عربي،|Arab", "ภาษาไทย|Thai"))


def test_script_runs_include_cjk_common_punctuation_and_preserve_neighboring_cjk_script() raises:
    var hani_only = build_script_map([e("Hani", "UserZH")])
    assert_true(slices("hi 测试？，。！：； end", hani_only) == l("测试？，。！：；|Hani"))
    assert_true(slices("hello？world", hani_only) == l("？|Hani"))
    assert_true(slices("？", hani_only) == l("？|Hani"))
    assert_equal(char_script_tag(0xFF1F, hani_only).value(), "Hani")
    assert_false(Bool(char_script_tag(0x3F, hani_only)))

    var multi = build_script_map(
        [e("Hani", "UserZH"), e("Hira", "UserHira"), e("Kana", "UserKana"), e("Hang", "UserHang"), e("Hebr", "UserHebr")]
    )
    assert_true(slices("あ？、。", multi) == l("あ？、。|Hira"))
    assert_true(slices("（あ）", multi) == l("（あ）|Hira"))
    assert_true(slices("テスト！", multi) == l("テスト！|Kana"))
    assert_true(slices("안녕？", multi) == l("안녕？|Hang"))
    assert_true(slices("שָׁלוֹם？", multi) == l("שָׁלוֹם|Hebr", "？|Hani"))
    assert_true(slices("（（（あ", multi) == l("（（（あ|Hira"))
    assert_true(slices("（（A（（い）", multi) == l("（（|Hani", "（（い）|Hira"))

    var many_q = String("")
    for _ in range(2048):
        many_q += "？"
    var runs = script_runs(many_q, hani_only)
    assert_equal(len(runs), 1)
    assert_equal(runs[0].start, 0)
    assert_equal(runs[0].end, len(many_q.as_bytes()))
    assert_equal(runs[0].tag, "Hani")
    var many_then_hira = many_q + "あ"
    var r2 = script_runs(many_then_hira, multi)
    assert_equal(len(r2), 1)
    assert_equal(r2[0].end, len(many_then_hira.as_bytes()))
    assert_equal(r2[0].tag, "Hira")

    var hira_only = build_script_map([e("Hira", "UserHira")])
    assert_equal(len(script_runs("？", hira_only)), 0)
    assert_true(slices("あ？", hira_only) == l("あ？|Hira"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
