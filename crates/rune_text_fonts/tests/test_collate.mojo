# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/collate/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_fonts.collate_fallback import (
    bcp47_to_icu_id,
    cmp_str,
    compare,
    compare_names,
    parse_posix_lang,
    posix_locale_candidates,
    push_lowercase,
)
from rune_text_fonts.fonts_globals import FontGlobals


def sort_by_cmp(items: List[String], tag: Optional[String], names: Bool) -> List[String]:
    var out = items.copy()
    for i in range(1, len(out)):
        var j = i
        while j > 0:
            var c: Int
            if names:
                c = compare_names(out[j], out[j - 1], tag)
            else:
                c = compare(out[j], out[j - 1], tag)
                if c == 0:
                    c = cmp_str(out[j], out[j - 1])
            if c < 0:
                var t = out[j]
                out[j] = out[j - 1]
                out[j - 1] = t^
                j -= 1
            else:
                break
    return out^


def sort_fallback(tag: Optional[String], items: List[String]) -> List[String]:
    return sort_by_cmp(items, tag, False)


def some(s: String) -> Optional[String]:
    return Optional[String](s)


def eq_list(got: List[String], want: List[String]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(got)):
        assert_equal(got[i], want[i])


def test_fallback_matches_turkish_alphabet_and_dotted_dotless_i() raises:
    eq_list(
        sort_fallback(some("tr"), ["Zemin", "Çizim", "Dere", "Şev", "Sokak", "ılık", "Irmak"]),
        ["Çizim", "Dere", "ılık", "Irmak", "Sokak", "Şev", "Zemin"],
    )
    eq_list(
        sort_fallback(some("tr-TR"), ["zeytin", "İz", "ilik", "Işık", "ılık"]),
        ["ılık", "Işık", "ilik", "İz", "zeytin"],
    )
    eq_list(
        sort_fallback(some("az"), ["z", "İz", "ılık", "ğ", "g", "h", "ç", "c", "d"]),
        ["c", "ç", "d", "g", "ğ", "h", "ılık", "İz", "z"],
    )


def test_fallback_matches_german_swedish_danish_spanish_french_and_polish() raises:
    eq_list(
        sort_fallback(some("de"), ["Zebra", "Öl", "Ober", "Arbeit", "Äpfel", "apfel"]),
        ["apfel", "Äpfel", "Arbeit", "Ober", "Öl", "Zebra"],
    )
    eq_list(sort_fallback(some("de"), ["strassen", "straße", "strasse"]), ["strasse", "straße", "strassen"])
    eq_list(
        sort_fallback(some("sv"), ["Örn", "Äpple", "År", "Zebra", "Ost", "apple"]),
        ["apple", "Ost", "Zebra", "År", "Äpple", "Örn"],
    )
    eq_list(sort_fallback(some("nb"), ["år", "ørn", "ære", "zebra", "ape"]), ["ape", "zebra", "ære", "ørn", "år"])
    eq_list(
        sort_fallback(some("es"), ["zapato", "ñandú", "nube", "oso", "niño"]),
        ["niño", "nube", "ñandú", "oso", "zapato"],
    )
    eq_list(
        sort_fallback(some("fr"), ["zèbre", "école", "ecole", "été", "arbre", "ça", "chat", "côte", "coté"]),
        ["arbre", "ça", "chat", "coté", "côte", "ecole", "école", "été", "zèbre"],
    )
    eq_list(sort_fallback(some("fr"), ["ë", "ê", "è", "é", "e"]), ["e", "é", "è", "ê", "ë"])
    eq_list(
        sort_fallback(some("pl"), ["ż", "ź", "z", "ł", "l", "m", "ć", "c", "d", "ą", "a", "b"]),
        ["a", "ą", "b", "c", "ć", "d", "l", "ł", "m", "z", "ź", "ż"],
    )
    eq_list(sort_fallback(some("cs"), ["d", "č", "c", "s", "ř", "r"]), ["c", "č", "d", "r", "ř", "s"])
    eq_list(sort_fallback(some("hr"), ["d", "ć", "č", "c", "e", "đ"]), ["c", "č", "ć", "d", "đ", "e"])
    eq_list(
        sort_fallback(some("et"), ["t", "ž", "z", "š", "s", "x", "ü", "ö", "ä", "õ", "w"]),
        ["s", "š", "z", "ž", "t", "w", "õ", "ä", "ö", "ü", "x"],
    )
    eq_list(sort_fallback(some("hu"), ["p", "ő", "ö", "ó", "o"]), ["o", "ó", "ö", "ő", "p"])
    eq_list(sort_fallback(some("is"), ["ö", "æ", "þ", "z", "e", "ð", "d"]), ["d", "ð", "e", "z", "þ", "æ", "ö"])


def test_fallback_root_places_non_ascii_latin_before_z() raises:
    for ch in ["ä", "é", "ç", "ğ", "ı", "İ", "ö", "ş", "ü", "ñ", "ł", "ø", "ș", "ț", "đ", "ă", "ệ"]:
        assert_equal(compare(String(ch), "z", None), -1)
    assert_equal(compare("école", "zebra", some("xx-ZZ")), -1)
    assert_equal(compare("äpfel", "zebra", some("")), -1)


def test_fallback_natural_digits_and_large_numbers() raises:
    eq_list(
        sort_fallback(some("en"), ["readme.txt", "README.md", "file10.rs", "file2.rs", "file1.rs", "File1.rs"]),
        ["File1.rs", "file1.rs", "file2.rs", "file10.rs", "README.md", "readme.txt"],
    )
    eq_list(
        sort_fallback(None, ["file10", "file2", "file002", "file1", "file01"]),
        ["file01", "file1", "file002", "file2", "file10"],
    )
    var big_a = "v9999999999999999999999999999999999999999"
    var big_b = "v10000000000000000000000000000000000000000"
    assert_equal(compare(big_a, big_b, None), -1)


def test_fallback_nfc_nfd_and_fullwidth_equivalence() raises:
    assert_equal(compare("café", "cafe\u0301", some("fr")), 0)
    assert_equal(compare("Äpfel", "A\u0308pfel", some("de")), 0)
    assert_equal(compare("Äpple", "A\u0308pple", some("sv")), 0)
    assert_equal(compare("Çizim", "C\u0327izim", some("tr")), 0)
    assert_equal(compare("İz", "I\u0307z", some("tr")), 0)
    assert_equal(compare("İz", "iz", some("tr")), 0)
    assert_equal(compare("ñandú", "n\u0303andu\u0301", some("es")), 0)
    assert_equal(compare("ē", "e\u0304", None), 0)
    assert_equal(compare("ａ", "a", some("en")), 0)
    assert_equal(compare("ＡＢＣ", "abc", some("en")), 0)


def test_fallback_handles_empty_and_nul_byte_strings() raises:
    assert_equal(compare("", "", None), 0)
    assert_equal(compare("", "\0", None), -1)
    assert_equal(compare("\0", "a", None), -1)
    assert_equal(compare("a\0b", "a\0c", None), -1)
    assert_equal(compare("a\0", "a", None), 1)
    assert_equal(compare("a\x002", "a\x0010", None), -1)


def full_cmp(x: String, y: String, tag: Optional[String]) -> Int:
    var c = compare(x, y, tag)
    if c != 0:
        return c
    return cmp_str(x, y)


def test_fallback_is_strict_total_order_across_languages() raises:
    var corpus: List[String] = [
        "", "\0", "a\0", "a\0b", "a\0c", " ", "-", ".", "_", "0", "00", "1", "01", "2", "10", "a", "A", "ａ", "ä",
        "a\u0308", "å", "æ", "ae", "ç", "c\u0327", "e", "é", "e\u0301", "è", "i", "I", "ı", "İ", "I\u0307", "n",
        "ñ", "ö", "ø", "s", "ss", "ß", "ş", "z", "Z", "file1", "File2", "file10", "\u0301", "α", "я", "中",
    ]
    var tags = List[Optional[String]]()
    tags.append(None)
    for t in ["en", "tr", "sv", "nb", "de", "es", "fr", "pl", "et"]:
        tags.append(some(String(t)))
    for tag in tags:
        for a in corpus:
            if full_cmp(a, a, tag) != 0:
                raise Error('reflexivity failed for ' + a)
            for b in corpus:
                var ab = full_cmp(a, b, tag)
                var ba = full_cmp(b, a, tag)
                if ab != -ba:
                    raise Error('antisymmetry failed for ' + a + ' ' + b)
                if ab == 0 and a != b:
                    raise Error('totality failed for ' + a + ' ' + b)
        var sorted = sort_fallback(tag, corpus)
        for i in range(len(sorted)):
            for j in range(i + 1, len(sorted)):
                if full_cmp(sorted[i], sorted[j], tag) != -1:
                    raise Error('transitivity failed for ' + sorted[i] + ' ' + sorted[j])


def bytes_of(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def test_locale_tag_helpers_parse_and_sanitize() raises:
    var a = bcp47_to_icu_id("en-US")
    assert_equal(String(unsafe_from_utf8=a.value()[: len(a.value()) - 1]), "en_US")
    assert_equal(a.value()[len(a.value()) - 1], 0)
    assert_equal(len(bcp47_to_icu_id("tr").value()), 3)
    assert_false(Bool(bcp47_to_icu_id("")))
    assert_false(Bool(bcp47_to_icu_id("en\0US")))
    assert_false(Bool(bcp47_to_icu_id("en/US")))

    assert_equal(parse_posix_lang("tr_TR.UTF-8").value(), "tr-TR")
    assert_equal(parse_posix_lang("de_DE.utf8@euro").value(), "de-DE")
    assert_false(Bool(parse_posix_lang("C")))
    assert_false(Bool(parse_posix_lang("C.UTF-8")))
    assert_false(Bool(parse_posix_lang("POSIX")))
    assert_false(Bool(parse_posix_lang("")))

    var tr = posix_locale_candidates("tr")
    var want1 = bytes_of("tr_TR.UTF-8")
    want1.append(0)
    var want2 = bytes_of("tr_TR.utf8")
    want2.append(0)
    var has1 = False
    var has2 = False
    for c in tr:
        if c == want1:
            has1 = True
        if c == want2:
            has2 = True
    assert_true(has1)
    assert_true(has2)
    var de_at = posix_locale_candidates("de-AT")
    var first = bytes_of("de_AT.UTF-8")
    first.append(0)
    assert_equal(de_at[0], first)
    var de_de = bytes_of("de_DE.UTF-8")
    de_de.append(0)
    var found = False
    for c in de_at:
        if c == de_de:
            found = True
    assert_true(found)
    assert_equal(len(posix_locale_candidates("123")), 0)

    var folded = List[UInt8]()
    push_lowercase("IİI\u0307A", True, folded)
    assert_equal(String(unsafe_from_utf8=folded), "ıiia")


def test_compare_names_respects_set_language() raises:
    var g = FontGlobals("")
    var prev = g.thread_language_guard_new()

    g.thread_language_guard_set(some("tr"))
    eq_list(
        sort_by_cmp(["Zemin", "Çizim", "Dere", "Şev", "Sokak", "ılık", "Irmak"], g.chosen_tag(), True),
        ["Çizim", "Dere", "ılık", "Irmak", "Sokak", "Şev", "Zemin"],
    )
    g.thread_language_guard_set(some("de"))
    eq_list(
        sort_by_cmp(["Zebra", "Öl", "Ober", "Arbeit", "Äpfel", "apfel"], g.chosen_tag(), True),
        ["apfel", "Äpfel", "Arbeit", "Ober", "Öl", "Zebra"],
    )
    g.thread_language_guard_set(some("sv"))
    eq_list(
        sort_by_cmp(["Örn", "Äpple", "Zebra", "Ost", "apple"], g.chosen_tag(), True),
        ["apple", "Ost", "Zebra", "Äpple", "Örn"],
    )
    g.thread_language_guard_set(some("en"))
    eq_list(
        sort_by_cmp(["file10.rs", "file2.rs", "file1.rs", "File1.rs", "zebra", "école"], g.chosen_tag(), True),
        ["école", "File1.rs", "file1.rs", "file2.rs", "file10.rs", "zebra"],
    )
    assert_equal(compare_names("école", "zebra", None), -1)
    g.thread_language_guard_set(some("not a tag!!!"))
    assert_equal(compare_names("file2", "file10", g.chosen_tag()), -1)
    assert_equal(compare_names("école", "zebra", g.chosen_tag()), -1)
    assert_equal(compare_names("a\0b", "a\0c", g.chosen_tag()), -1)
    assert_equal(compare_names("", "", g.chosen_tag()), 0)
    g.thread_language_guard_set(some("tr"))
    eq_list(
        sort_by_cmp(["Zemin", "Çizim", "Dere", "Şev", "Sokak", "ılık", "Irmak", "file10", "file2"], g.chosen_tag(), True),
        ["Çizim", "Dere", "file2", "file10", "ılık", "Irmak", "Sokak", "Şev", "Zemin"],
    )
    g.thread_language_guard_drop(prev)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
