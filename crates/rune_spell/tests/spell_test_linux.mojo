# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/linux_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the Linux Hunspell backend: tag normalization, locale and directory resolution, encodings,
word filtering, dictionary discovery and the backend lifecycle against synthetic directories.

Not ported: `manifest_gates_rune_hunspell_behind_hunspell_feature` (asserts Cargo manifest text) and
the `linux_no_default_features_falls_back_to_noop` cfg test (no Cargo features here).
"""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_spell.spell_hunspell import escape_dic_word, parse, suggest
from rune_spell.spell_lib import Spell
from rune_spell.spell_linux import (
    EnvVars,
    LinuxBackend,
    discover_in,
    normalize_tag,
    path_eq,
    preferred_from,
    search_dirs_from,
)
from rune_spell.spell_tags import default_languages, resolve_languages
from rune_spell.tests.spell_test_util import (
    TempDir,
    assert_ranges,
    assert_strs,
    bad_words,
    bytes_of,
    cat,
    chk,
    contains,
    parse_ok,
    raw,
    strs,
    symlink,
    words_at,
)
from rune_hunspell.hunspell_lib import Dictionary

comptime EN_AFF = "SET UTF-8\nTRY esianrtolcdugmphbyfvkwz'\nSFX S Y 1\nSFX S 0 s .\n"
comptime EN_DIC = "5\nhello\nworld\ncat/S\ndon't\nspelling\n"
comptime DE_AFF = "SET UTF-8\nTRY enisratdhulcgmobwfkz\n"
comptime DE_DIC = "3\nhallo\nwelt\nkatze\n"
comptime AR_AFF = "SET UTF-8\nTRY ابلتثجحخدذرزسشصضطظعغفقكلمنهوي\n"
comptime AR_DIC = "2\nمرحبا\nعالم\n"


def norm_is(raw_tag: String, want: String) raises:
    var t = normalize_tag(raw_tag)
    assert_true(Bool(t))
    assert_equal(t.value(), want)


def norm_none(raw_tag: String) raises:
    assert_false(Bool(normalize_tag(raw_tag)))


def test_normalize_tag_handles_bcp47_and_rejects_invalid() raises:
    norm_is("en_US", "en-US")
    norm_is("en_us", "en-US")
    norm_is("DE_at", "de-AT")
    norm_is("zh_hans", "zh-Hans")
    norm_is("zh_hans_cn", "zh-Hans-CN")
    norm_is("es_419", "es-419")
    norm_is("fr", "fr")
    norm_is("de_DE_frami", "de-DE-frami")

    norm_none("")
    norm_none("   ")
    norm_none("a")
    norm_none("123_US")
    norm_none("en__US")
    norm_none("-en")
    norm_none("en.US")


def test_preferred_from_follows_posix_precedence_and_skips_c_posix() raises:
    var env = EnvVars()
    env.set("LANGUAGE", "de_AT:C:fr_FR.UTF-8@euro:POSIX:de-AT")
    env.set("LC_ALL", "es_MX.UTF-8")
    env.set("LC_MESSAGES", "fr_FR.UTF-8")
    env.set("LANG", "en_US.UTF-8")
    assert_strs(preferred_from(env), strs("de-AT", "fr-FR", "es-MX", "en-US"))

    var only_c = EnvVars()
    only_c.set("LC_ALL", "C.UTF-8")
    only_c.set("LANG", "POSIX")
    assert_equal(len(preferred_from(only_c)), 0)

    assert_equal(len(preferred_from(EnvVars())), 0)


def has_path(dirs: List[String], p: String) -> Bool:
    for i in range(len(dirs)):
        if path_eq(dirs[i], p):
            return True
    return False


def test_search_dirs_from_follows_dicpath_xdg_and_system_order() raises:
    var env = EnvVars()
    env.set("DICPATH", "/custom/one:/custom/two")
    env.set("XDG_DATA_HOME", "/xdg/data")
    env.set("HOME", "/home/user")
    env.set("XDG_DATA_DIRS", "/opt/share:relative/ignored")
    var dirs = search_dirs_from(env)
    assert_equal(dirs[0], "/custom/one")
    assert_equal(dirs[1], "/custom/two")
    assert_equal(dirs[2], "/xdg/data/hunspell")
    assert_equal(dirs[3], "/opt/share/hunspell")
    assert_false(has_path(dirs, "relative/ignored/hunspell"))
    assert_true(has_path(dirs, "/usr/share/hunspell"))
    assert_true(has_path(dirs, "/usr/share/myspell/dicts"))
    assert_true(has_path(dirs, "/usr/share/myspell"))
    assert_true(has_path(dirs, "/usr/local/share/hunspell"))

    # Relative XDG_DATA_HOME falls back to $HOME/.local/share/hunspell per XDG spec.
    var env2 = EnvVars()
    env2.set("XDG_DATA_HOME", "relative/data")
    env2.set("HOME", "/home/user")
    var fallback = search_dirs_from(env2)
    assert_equal(fallback[0], "/home/user/.local/share/hunspell")


def test_hunspell_decoding_handles_utf8_bom_iso8859_1_and_iso8859_15() raises:
    # UTF-8 with BOM on both files.
    var bom = raw(0xEF, 0xBB, 0xBF)
    var d = parse_ok(cat(bom, bytes_of(EN_AFF)), cat(bom, bytes_of(EN_DIC)))
    assert_true(chk(d, "hello"))
    assert_true(chk(d, "cats"))

    # ISO-8859-1: "café" where é = 0xE9.
    var l1 = parse_ok(bytes_of("SET ISO8859-1\n"), cat(cat(bytes_of("1\ncaf"), raw(0xE9)), bytes_of("\n")))
    assert_true(chk(l1, "caf\u00E9"))
    assert_false(chk(l1, "cafez"))

    # ISO-8859-15: "cœur" where œ = 0xBD.
    var l9 = parse_ok(bytes_of("SET ISO8859-15\n"), cat(cat(bytes_of("1\nc"), raw(0xBD)), bytes_of("ur\n")))
    assert_true(chk(l9, "c\u0153ur"))

    # Unsupported encoding with non-UTF-8 bytes returns None cleanly.
    var bad = parse(bytes_of("SET KOI8-R\n"), cat(bytes_of("1\n"), raw(0xFF, 0xFE, 0x0A)))
    assert_false(Bool(bad))


def test_hunspell_word_filtering_skips_code_urls_acronyms_and_checks_rtl() raises:
    var en_aff = bytes_of(EN_AFF)
    var en_dic = bytes_of(EN_DIC)
    # Empty and whitespace.
    assert_equal(len(bad_words(en_aff, en_dic, "")), 0)
    assert_equal(len(bad_words(en_aff, en_dic, "   \n\t ")), 0)

    # Prose vs code/URLs/acronyms/digits/single letters.
    var text = "hello helo https://example.com foo/bar std::vec a_b HTTP camelCase v2 a don't"
    assert_strs(bad_words(en_aff, en_dic, text), strs("helo"))

    # RTL Arabic prose checks valid vs misspelled words with exact byte ranges.
    var rtl = "مرحبا خطااا عالم"
    assert_strs(bad_words(bytes_of(AR_AFF), bytes_of(AR_DIC), rtl), strs("خطااا"))


def test_discover_in_pairs_dicts_overrides_by_priority_and_ignores_orphans() raises:
    var hi = TempDir("hi")
    var lo = TempDir("lo")

    # Higher-priority dir has en_US (custom) and an orphan hyphenation .dic.
    hi.write("en_US.aff", bytes_of(EN_AFF))
    hi.write("en_US.dic", bytes_of("1\noverrideword\n"))
    hi.write("hyph_en_US.dic", bytes_of("1\nhyphen\n"))
    hi.write("orphan.aff", bytes_of(EN_AFF))
    hi.write("README_en_US.txt", bytes_of("readme"))

    # Lower-priority dir has duplicate en-US (must lose to hi) and de_DE.
    lo.write("en-US.aff", bytes_of(EN_AFF))
    lo.write("en-US.dic", bytes_of(EN_DIC))
    lo.write("de_DE.aff", bytes_of(DE_AFF))
    lo.write("de_DE.dic", bytes_of(DE_DIC))

    var dirs = List[String]()
    dirs.append(hi.join("does-not-exist"))
    dirs.append(hi.path)
    dirs.append(lo.path)
    var catalog = discover_in(dirs)
    assert_equal(len(catalog), 2)
    assert_equal(catalog[0].tag, "en-US")
    assert_equal(catalog[1].tag, "de-DE")
    assert_equal(catalog[0].dic, hi.join("en_US.dic"))  # earlier dir wins on duplicate tag
    hi.cleanup()
    lo.cleanup()


def one(d: String) -> List[String]:
    var l = List[String]()
    l.append(d)
    return l^


def test_linux_backend_lifecycle_check_suggest_learn_multilingual_and_reload() raises:
    var dir = TempDir("lifecycle")
    dir.write("en_US.aff", bytes_of(EN_AFF))
    dir.write("en_US.dic", bytes_of(EN_DIC))
    dir.write("de_DE.aff", bytes_of(DE_AFF))
    dir.write("de_DE.dic", bytes_of(DE_DIC))

    var backend = LinuxBackend.with_dirs(one(dir.path), strs("de-AT"))
    var available = backend.available()
    assert_strs(available, strs("de-DE", "en-US"))

    # Default languages for de-AT resolve to de-DE plus en-US fallback.
    var defaults = default_languages(available, backend.preferred())
    assert_strs(defaults, strs("de-DE", "en-US"))

    # Multilingual check: valid in either language passes, invalid in both is flagged.
    var text = "hello hallo cats helo"
    var bad = backend.misspelled(1, defaults, text, 1)
    assert_strs(words_at(text, bad), strs("helo"))
    assert_strs(backend.loaded_tags(), strs("de-DE", "en-US"))

    # Suggestions include close corrections from loaded dictionaries.
    var suggestions = backend.suggest(1, defaults, "helo", 1)
    assert_true(contains(suggestions, "hello"))

    # Learn adds the word in memory immediately for active dictionaries.
    backend.learn("helo")
    assert_equal(len(backend.misspelled(1, defaults, "hello helo", 1)), 0)

    # Switching languages (generation bump) drops deselected dicts and re-applies learned words.
    var only_de = resolve_languages(available, strs("de-DE"), backend.preferred())
    assert_strs(only_de, strs("de-DE"))
    var t2 = "hello hallo helo"
    var bad_de = backend.misspelled(2, only_de, t2, 2)
    assert_strs(words_at(t2, bad_de), strs("hello"))  # en-US unloaded; learned 'helo' retained
    assert_strs(backend.loaded_tags(), strs("de-DE"))

    # Adding en-US back reuses de-DE and reloads en-US with learned words applied.
    var both = resolve_languages(available, strs("de-DE", "en-US"), backend.preferred())
    assert_equal(len(backend.misspelled(3, both, "hello hallo helo", 3)), 0)
    assert_strs(backend.loaded_tags(), strs("de-DE", "en-US"))
    dir.cleanup()


def test_linux_backend_handles_missing_and_corrupt_dictionaries_gracefully() raises:
    var empty_dir = TempDir("empty")
    var empty = LinuxBackend.with_dirs(one(empty_dir.path), strs("en-US"))
    assert_equal(len(empty.available()), 0)
    assert_equal(len(empty.misspelled(0, List[String](), "helo wrld", 0)), 0)
    assert_equal(len(empty.suggest(0, List[String](), "helo", 0)), 0)
    empty.learn("customword")

    var corrupt_dir = TempDir("corrupt")
    corrupt_dir.write("en_US.aff", bytes_of(EN_AFF))
    corrupt_dir.write("en_US.dic", bytes_of("not-a-count\nhello\n"))
    corrupt_dir.write("de_DE.aff", bytes_of(DE_AFF))
    corrupt_dir.write("de_DE.dic", bytes_of(DE_DIC))

    var mixed = LinuxBackend.with_dirs(one(corrupt_dir.path), strs("en-US", "de-DE"))
    var active = strs("en-US", "de-DE")
    # Corrupt en-US is skipped without failing; valid de-DE still checks words.
    var bad = mixed.misspelled(1, active, "hallo helo", 1)
    assert_strs(words_at("hallo helo", bad), strs("helo"))
    assert_strs(mixed.loaded_tags(), strs("de-DE"))
    empty_dir.cleanup()
    corrupt_dir.cleanup()


def test_system_platform_smoke_does_not_fail_without_dictionaries() raises:
    # Smoke check against the process environment without failing when no dicts are installed.
    var s = Spell.system()
    _ = s.available_languages()
    _ = s.languages()
    _ = s.misspelled("hello world")


def test_escape_dic_word_handles_plain_and_slash_words() raises:
    assert_equal(escape_dic_word("hello"), "hello")
    assert_equal(escape_dic_word("a/b"), "a\\/b")
    assert_equal(escape_dic_word("a\\b"), "a\\\\b")


def test_discover_in_follows_symlinks_like_distro_hunspell_dirs() raises:
    var dir = TempDir("symlinks")
    dir.write("en_US.aff", bytes_of(EN_AFF))
    dir.write("en_US.dic", bytes_of(EN_DIC))
    symlink(dir.join("en_US.aff"), dir.join("en_CA.aff"))
    symlink(dir.join("en_US.dic"), dir.join("en_CA.dic"))

    var catalog = discover_in(one(dir.path))
    assert_equal(len(catalog), 2)
    assert_equal(catalog[0].tag, "en-CA")
    assert_equal(catalog[1].tag, "en-US")

    var backend = LinuxBackend.with_dirs(one(dir.path), strs("en-CA"))
    var active = strs("en-CA")
    assert_equal(len(backend.misspelled(1, active, "hello world", 1)), 0)
    assert_ranges(backend.misspelled(1, active, "helo", 1), (0, 4))
    dir.cleanup()


def test_hunspell_compoundrule_ordinals_and_everyday_typo_suggestions() raises:
    var ord_aff = "SET UTF-8\nCOMPOUNDMIN 1\nONLYINCOMPOUND c\nCOMPOUNDRULE 2\nCOMPOUNDRULE n*1t\nCOMPOUNDRULE n*mp\n"
    var ord_dic = "7\n0/nm\n0th/pt\n1/n1\n1st/p\n1th/tc\n2/nm\n2nd/p\n"
    var ord = parse_ok(bytes_of(ord_aff), bytes_of(ord_dic))
    var valid = strs("1st", "2nd", "11th", "21st", "22nd", "100th")
    for i in range(len(valid)):
        assert_true(chk(ord, valid[i]))
    var invalid = strs("1th", "11st", "21th")
    for i in range(len(invalid)):
        assert_false(chk(ord, invalid[i]))

    var sug_aff = "SET UTF-8\nTRY esianrtolcdugmphbyfvkwzESIANRTOLCDUGMPHBYFVKWZ'\n"
    var sug_dic = "6\ntomorrow\ndisappoint\nrestaurant\nrhythm\nbridge\nWednesday\n"
    var typos = strs("tommorow", "dissapoint", "restaraunt", "rythym", "brigde", "wednsday")
    var wants = strs("tomorrow", "disappoint", "restaurant", "rhythm", "bridge", "Wednesday")
    for i in range(len(typos)):
        var dicts = List[Dictionary]()
        dicts.append(parse_ok(bytes_of(sug_aff), bytes_of(sug_dic)))
        var got = suggest(dicts, typos[i])
        assert_true(contains(got, wants[i]))
    var dicts = List[Dictionary]()
    dicts.append(parse_ok(bytes_of(sug_aff), bytes_of(sug_dic)))
    assert_equal(len(suggest(dicts, "zzzzzz")), 0)

    var dir = TempDir("ngram-8885")
    dir.write("en_US.aff", bytes_of(sug_aff))
    dir.write("en_US.dic", bytes_of(sug_dic))
    var backend = LinuxBackend.with_dirs(one(dir.path), strs("en-US"))
    var active = strs("en-US")
    assert_true(contains(backend.suggest(1, active, "tommorow", 1), "tomorrow"))
    assert_true(contains(backend.suggest(1, active, "rythym", 1), "rhythm"))
    dir.cleanup()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
