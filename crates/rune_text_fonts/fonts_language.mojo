# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/language.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The language an app's text is in: detection from a text's scripts, per-paragraph detection, and
the CJK font families each writing system prefers (`register`).

The process-wide chosen language (`CHOSEN`, `EPOCH`, the thread-local `ThreadLanguageGuard`) is the
`ChosenLanguage` struct inside `FontGlobals` (`fonts_globals.mojo`); `FontState::{language,
set_language, follow_language}` are in `fonts_state.mojo`. Platform branch: Apple (the
`target_vendor = "apple"` Traditional / Hong Kong / Macau lists) is chosen with `CompilationTarget`."""
from std.sys.info import CompilationTarget
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_util import contains_ascii_ci, decode_at, is_ascii_str
from rune_text_types.tt_locale import FallbackKey, Language, Script, language_parse


def _lang_is(l: Optional[Language], tag: String) -> Bool:
    return l.__bool__() and l.value().language() == tag


def of_text_non_ascii(text: String, chosen: Optional[Language]) -> Optional[Language]:
    """Japanese when the text has kana, Korean when Hangul, Traditional Chinese when Bopomofo,
    otherwise the interface language; Han text under a non-CJK interface takes Simplified Chinese."""
    var han = False
    var tag = String("")
    var b = text.as_bytes()
    var i = 0
    while i < len(b):
        var d = decode_at(b, i)
        i += d[1]
        var c = d[0]
        if (c >= 0x3041 and c <= 0x309F) or (c >= 0x30A0 and c <= 0x30FF) or (c >= 0x31F0 and c <= 0x31FF) or (c >= 0xFF66 and c <= 0xFF9F):
            tag = "ja"
            break
        if (
            (c >= 0x1100 and c <= 0x11FF)
            or (c >= 0x3130 and c <= 0x318F)
            or (c >= 0xA960 and c <= 0xA97F)
            or (c >= 0xAC00 and c <= 0xD7AF)
            or (c >= 0xD7B0 and c <= 0xD7FF)
        ):
            tag = "ko"
            break
        if (c >= 0x3100 and c <= 0x312F) or (c >= 0x31A0 and c <= 0x31BF):
            tag = "zh-TW"
            break
        if (c >= 0x3400 and c <= 0x4DBF) or (c >= 0x4E00 and c <= 0x9FFF) or (c >= 0xF900 and c <= 0xFAFF) or (c >= 0x20000 and c <= 0x3FFFF):
            han = True
    var cjk = False
    if chosen:
        var l = chosen.value().language()
        cjk = l == "ja" or l == "ko" or l == "zh"
    if len(tag.as_bytes()) != 0:
        # The chosen language already writes that script: its own tag.
        if chosen and chosen.value().language() == String(tag[byte=0:2]):
            return chosen
    elif han and not cjk:
        tag = "zh-CN"
    else:
        return chosen
    return language_parse(tag)


def of_text(text: String, chosen: Optional[Language]) -> Optional[Language]:
    if is_ascii_str(text):
        return chosen
    return of_text_non_ascii(text, chosen)


@fieldwise_init
struct LanguageOverride(Copyable):
    var start: Int
    var end: Int
    var language: Optional[Language]


@fieldwise_init
struct ParagraphLanguages(Copyable):
    var default: Optional[Language]
    var overrides: List[LanguageOverride]


def _lang_eq(a: Optional[Language], b: Optional[Language]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def paragraph_languages(text: String, chosen: Optional[Language]) -> ParagraphLanguages:
    """Per-paragraph detection (split on `\\n`, `\\r`, `\\u2029`, `\\r\\n` kept as one break),
    coalesced `(range, language)` overrides and the default layout language."""
    var out = List[LanguageOverride]()
    if is_ascii_str(text):
        return ParagraphLanguages(chosen, out^)
    var b = text.as_bytes()
    var has_break = False
    var k = 0
    while k < len(b):
        var d = decode_at(b, k)
        if d[0] == 10 or d[0] == 13 or d[0] == 0x2029:
            has_break = True
            break
        k += d[1]
    if not has_break:
        return ParagraphLanguages(of_text_non_ascii(text, chosen), out^)
    var have_default = False
    var default = Optional[Language]()
    var start = 0
    while start < len(b):
        var end = len(b)
        var j = start
        while j < len(b):
            var d = decode_at(b, j)
            if d[0] == 10 or d[0] == 13 or d[0] == 0x2029:
                end = j + d[1]
                if d[0] == 13 and end < len(b) and b[end] == 10:
                    end += 1
                break
            j += d[1]
        var para = String(unsafe_from_utf8=b[start:end])
        var lang = of_text(para, chosen)
        if not have_default:
            default = lang
            have_default = True
        if not _lang_eq(lang, default):
            var n = len(out)
            if n > 0 and out[n - 1].end == start and _lang_eq(out[n - 1].language, lang):
                out[n - 1].end = end
            else:
                out.append(LanguageOverride(start, end, lang))
        start = end
    if have_default:
        return ParagraphLanguages(default, out^)
    return ParagraphLanguages(chosen, out^)


# ---------------------------------------------------------------- writings


struct Writing(Copyable):
    """A CJK writing system: the parts of family names that draw it, most preferred first, and of
    names that match those but draw another."""

    var families: List[String]
    var not_: List[String]

    def __init__(out self, var families: List[String], var not_: List[String]):
        self.families = families^
        self.not_ = not_^


def japanese() -> Writing:
    return Writing(
        ["Hiragino Sans", "Hiragino Kaku Gothic", "ヒラギノ角ゴ", "Yu Gothic", "Meiryo", "CJK JP", "Noto Sans JP", "Source Han Sans JP"],
        ["Hiragino Sans GB", " GB"],
    )


def korean() -> Writing:
    return Writing(["SD Gothic", "Malgun", "CJK KR", "Noto Sans KR", " KR", "AppleGothic", "Nanum"], List[String]())


def simplified() -> Writing:
    return Writing(
        ["PingFang UI SC", "PingFang SC", "Microsoft YaHei", "CJK SC", "Noto Sans SC", "Source Han Sans SC", "Hiragino Sans GB", "Heiti SC", "STHeiti"],
        List[String](),
    )


def _sc_tail() -> List[String]:
    return ["Microsoft YaHei", "CJK SC", "Noto Sans SC", "Source Han Sans SC", "Hiragino Sans GB", "Heiti SC", "STHeiti"]


def traditional() -> Writing:
    var f: List[String]
    comptime if CompilationTarget.is_macos():
        f = ["PingFang UI TC", "PingFang TC", "PingFang UI SC", "PingFang SC", "Microsoft JhengHei", "CJK TC", "Noto Sans TC", "Source Han Sans TC", "Heiti TC"]
    else:
        f = ["PingFang UI TC", "PingFang TC", "Microsoft JhengHei", "CJK TC", "Noto Sans TC", "Source Han Sans TC", "Heiti TC", "PingFang UI SC", "PingFang SC"]
    for s in _sc_tail():
        f.append(s)
    return Writing(f^, List[String]())


def hong_kong() -> Writing:
    var f: List[String]
    comptime if CompilationTarget.is_macos():
        f = [
            "PingFang UI HK", "PingFang HK", "PingFang UI TC", "PingFang TC", "PingFang UI SC", "PingFang SC",
            "CJK HK", "Noto Sans HK", "Source Han Sans HC", "Microsoft JhengHei", "CJK TC", "Noto Sans TC",
            "Source Han Sans TC", "Heiti TC",
        ]
    else:
        f = [
            "PingFang UI HK", "PingFang HK", "CJK HK", "Noto Sans HK", "Source Han Sans HC", "PingFang UI TC",
            "PingFang TC", "Microsoft JhengHei", "CJK TC", "Noto Sans TC", "Source Han Sans TC", "Heiti TC",
            "PingFang UI SC", "PingFang SC",
        ]
    for s in _sc_tail():
        f.append(s)
    return Writing(f^, List[String]())


def macau() -> Writing:
    var f: List[String]
    comptime if CompilationTarget.is_macos():
        f = [
            "PingFang UI MO", "PingFang MO", "PingFang UI TC", "PingFang TC", "PingFang UI SC", "PingFang SC",
            "Microsoft JhengHei", "CJK TC", "Noto Sans TC", "Source Han Sans TC", "Heiti TC",
        ]
    else:
        f = [
            "PingFang UI MO", "PingFang MO", "PingFang UI TC", "PingFang TC", "Microsoft JhengHei", "CJK TC",
            "Noto Sans TC", "Source Han Sans TC", "Heiti TC", "PingFang UI SC", "PingFang SC",
        ]
    for s in _sc_tail():
        f.append(s)
    return Writing(f^, List[String]())


def draws(writing: Writing, name: String) -> Optional[Int]:
    """Where `name` stands in `writing`'s preference, if it draws it."""
    for part in writing.not_:
        if contains_ascii_ci(name, part):
            return None
    for i in range(len(writing.families)):
        if contains_ascii_ci(name, writing.families[i]):
            return Optional[Int](i)
    return None


def order(names: List[Optional[String]], writing: Writing) -> List[Int]:
    """`names` reordered for `writing`: its families first, in its order of preference, then the
    rest as they were."""
    var preferred = List[Tuple[Int, Int]]()
    for i in range(len(names)):
        if not names[i]:
            continue
        var d = draws(writing, names[i].value())
        if d:
            preferred.append((d.value(), i))
    # Each index is unique, so the pair order is total: an insertion sort is exact.
    for i in range(1, len(preferred)):
        var j = i
        while j > 0 and (preferred[j][0] < preferred[j - 1][0] or (preferred[j][0] == preferred[j - 1][0] and preferred[j][1] < preferred[j - 1][1])):
            var t = preferred[j]
            preferred[j] = preferred[j - 1]
            preferred[j - 1] = t
            j -= 1
    var taken = List[Bool]()
    for _ in range(len(names)):
        taken.append(False)
    var out = List[Int]()
    for p in preferred:
        taken[p[1]] = True
        out.append(p[1])
    for i in range(len(names)):
        if not taken[i]:
            out.append(i)
    return out^


def _starts_with(next: List[FamilyId], prev: List[FamilyId]) -> Bool:
    if len(prev) > len(next):
        return False
    for i in range(len(prev)):
        if next[i] != prev[i]:
            return False
    return True


def _add(
    mut collection: FontCollection,
    names: List[Optional[String]],
    fallbacks: List[FamilyId],
    script: String,
    locale: Optional[String],
    writing: Writing,
    mut reordered: Bool,
):
    var lang = Optional[Language]()
    if locale:
        lang = language_parse(locale.value())
    var key = FallbackKey(Script.from_str(script), lang)
    var prev = collection.fallback_families(key)
    var next = List[FamilyId]()
    for i in order(names, writing):
        next.append(fallbacks[i])
    var changed_prefix = len(prev) != 0 and not _starts_with(next, prev)
    if collection.set_fallbacks(key, next) and changed_prefix:
        reordered = True


def register(mut collection: FontCollection, fallbacks: List[FamilyId]) -> Bool:
    """Sets `fallbacks` (every CJK font, in load order) as each CJK script's, ordered for the
    writing each script and language implies. True when a previously non-empty list was reordered,
    shortened, or had an entry inserted ahead of an existing one."""
    var names = List[Optional[String]]()
    for id in fallbacks:
        names.append(collection.family_name(id))
    var reordered = False
    _add(collection, names, fallbacks, "Hani", None, simplified(), reordered)
    _add(collection, names, fallbacks, "Hani", Optional[String]("zh-SG"), simplified(), reordered)
    _add(collection, names, fallbacks, "Hani", Optional[String]("ja"), japanese(), reordered)
    _add(collection, names, fallbacks, "Hani", Optional[String]("ko"), korean(), reordered)
    _add(collection, names, fallbacks, "Hani", Optional[String]("zh-TW"), traditional(), reordered)
    _add(collection, names, fallbacks, "Hani", Optional[String]("zh-HK"), hong_kong(), reordered)
    _add(collection, names, fallbacks, "Hani", Optional[String]("zh-MO"), macau(), reordered)
    _add(collection, names, fallbacks, "Hira", None, japanese(), reordered)
    _add(collection, names, fallbacks, "Kana", None, japanese(), reordered)
    _add(collection, names, fallbacks, "Hang", None, korean(), reordered)
    _add(collection, names, fallbacks, "Bopo", None, traditional(), reordered)
    return reordered
