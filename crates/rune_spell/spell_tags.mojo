# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Language-tag matching and dictionary resolution (`base_language`, `tags_match`, `match_tag`,
`resolve_languages`, `default_languages`, `active_dicts`, DIALECTS names)."""

from rune_spell.spell_util import str_eq_ignore_ascii_case, trim_str


def base_language(tag: String) -> String:
    """Primary language subtag of a BCP 47 / POSIX tag (`en-AU` and `en_AU` both yield `en`)."""
    var t = trim_str(tag)
    var b = t.as_bytes()
    for i in range(len(b)):
        if b[i] == 45 or b[i] == 95:
            return String(unsafe_from_utf8=b[:i])
    return t^


def _norm(c: UInt8) -> UInt8:
    if c == 95:
        return 45
    if c >= 65 and c <= 90:
        return c + 32
    return c


def tags_match(a: String, b: String) -> Bool:
    """Exact tag equality ignoring ASCII case and `-` vs `_` separators."""
    var ta = trim_str(a)
    var tb = trim_str(b)
    var x = ta.as_bytes()
    var y = tb.as_bytes()
    if len(x) != len(y):
        return False
    for i in range(len(x)):
        if _norm(x[i]) != _norm(y[i]):
            return False
    return True


def match_tag(available: List[String], requested: String) -> Optional[String]:
    """Finds the best available dictionary for `requested`: exact match (case/`_`-insensitive), then a
    bare base-language dictionary (`de`), then any regional dictionary sharing the exact primary
    language subtag (`de-DE`), never matching unrelated languages by prefix."""
    var base = base_language(requested)
    if base.byte_length() == 0:
        return None
    for i in range(len(available)):
        if tags_match(available[i], requested):
            return available[i]
    for i in range(len(available)):
        if tags_match(available[i], base):
            return available[i]
    for i in range(len(available)):
        if str_eq_ignore_ascii_case(base_language(available[i]), base):
            return available[i]
    return None


def _has_tag(list: List[String], tag: String) -> Bool:
    for i in range(len(list)):
        if tags_match(list[i], tag):
            return True
    return False


def resolve_languages(available: List[String], chosen: List[String], preferred: List[String]) -> List[String]:
    """Resolves active dictionaries from explicit `chosen` overrides, falling back to `preferred`."""
    var resolved = List[String]()
    for i in range(len(chosen)):
        var m = match_tag(available, chosen[i])
        if m:
            var matched = m.value()
            if not _has_tag(resolved, matched):
                resolved.append(matched)
    if len(resolved) > 0:
        return resolved^
    return default_languages(available, preferred)


def _base_eq(a: String, b: String) -> Bool:
    return str_eq_ignore_ascii_case(base_language(a), base_language(b))


def default_languages(available: List[String], preferred: List[String]) -> List[String]:
    """Desktop's `defaultSpellcheckLanguages`: one dictionary per preferred language, then US English
    when none of them is English, as prompts mix prose with English code terms."""
    var found = List[String]()
    for i in range(len(preferred)):
        var m = match_tag(available, preferred[i])
        if m:
            var language = m.value()
            var dup = False
            for k in range(len(found)):
                if _base_eq(found[k], language):
                    dup = True
                    break
            if not dup:
                found.append(language)
    for k in range(len(found)):
        if str_eq_ignore_ascii_case(base_language(found[k]), "en"):
            return found^
    for i in range(len(available)):
        if tags_match(available[i], "en-US"):
            found.append(available[i])
            break
    return found^


def active_dict_indices(loaded_tags: List[String], active: List[String]) -> List[Int]:
    """Indices of the loaded dictionaries (by tag) that are in `active`, so deselected dictionaries
    stop being consulted without being unloaded (`active_dicts`)."""
    var idx = List[Int]()
    for i in range(len(loaded_tags)):
        for k in range(len(active)):
            if tags_match(loaded_tags[i], active[k]):
                idx.append(i)
                break
    return idx^


def dialect_name(tag: String) -> Optional[String]:
    """CLDR's English dialect names, which `Intl.DisplayNames` uses over "Language (Region)"."""
    var tags: List[StaticString] = [
        "ar-001", "de-AT", "de-CH", "en-AU", "en-CA", "en-GB", "en-US", "es-419", "es-ES", "es-MX",
        "fa-AF", "fr-CA", "fr-CH", "nl-BE", "pt-BR", "pt-PT", "ro-MD", "sw-CD", "zh-Hans", "zh-Hant",
    ]
    var names: List[StaticString] = [
        "Modern Standard Arabic", "Austrian German", "Swiss High German", "Australian English",
        "Canadian English", "British English", "American English", "Latin American Spanish",
        "European Spanish", "Mexican Spanish", "Dari", "Canadian French", "Swiss French", "Flemish",
        "Brazilian Portuguese", "European Portuguese", "Moldavian", "Congo Swahili",
        "Simplified Chinese", "Traditional Chinese",
    ]
    for i in range(len(tags)):
        if tags_match(String(tags[i]), tag):
            return String(names[i])
    return None
