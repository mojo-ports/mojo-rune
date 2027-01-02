# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/cldr.rs (lines 88-410 region: fallback chains and parent_override)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CLDR language-priority fallback chains and the explicit `parentLocales` overrides.

Port notes: upstream's `LocaleId::for_each_fallback` and `for_each_plural_fallback` take a visiting
closure and every caller stops at its first hit. They are ported as `fallback_chain` and
`plural_fallback_chain`, which return the visited tags in order (the callers scan the list and stop
at the first hit, which is the same result because the visitors are pure). They live in their own
module (not in `cldr/mod.mojo`) so `plurals`, `numbers` and `lists` can use them without an import cycle.
"""

from rune_i18n.cldr.likely import get_l, get_lr
from rune_i18n.cldr.types import Lang, LocaleId, Region, Script, lang_und


@fieldwise_init
struct Parent(Copyable):
    var lang: Lang
    var script: Optional[Script]
    var region: Optional[Region]


def _in(word: String, members: String) -> Bool:
    """True when the space separated `members` contain `word`."""
    var idx = (String(" ") + members + String(" ")).find(String(" ") + word + String(" "))
    return Bool(idx)


comptime _EN_001 = "150 AG AI AU BB BM BS BW BZ CC CK CM CX CY DG DM ER FJ FK FM GB GD GG GH GI GM GS GY HK ID IE IL IM IN IO JE JM KE KI KN KY LC LR LS MG MO MS MT MU MV MW MY NA NF NG NR NU NZ PG PK PN PW RW SB SC SD SG SH SL SS SX SZ TC TK TO TT TV TZ UG VC VG VU WS ZA ZM ZW"
comptime _EN_150 = "AT BE CH CZ DE DK EE ES FI FR GE HU IT LT LV NL NO PL PT RO SE SI SK UA"
comptime _ES_419 = "AR BO BR BZ CL CO CR CU DO EC GT HN JP MX NI PA PE PR PY SV US UY VE"
comptime _PT_PT = "AO CH CV FR GQ GW LU MO MZ ST TL"


def parent_override(lang: Lang, script: Optional[Script], region: Optional[Region]) -> Optional[Parent]:
    """Explicit CLDR `parentLocales` overrides (all 152 entries)."""
    var l = lang.text
    var has_s = Bool(script)
    var has_r = Bool(region)
    var s = script.value().text if has_s else String("")
    var r = region.value().text if has_r else String("")
    if l == "en" and not has_s and has_r and _in(r, _EN_001):
        return Parent(Lang("en"), None, Region("001"))
    if l == "en" and not has_s and has_r and _in(r, _EN_150):
        return Parent(Lang("en"), None, Region("150"))
    if l == "es" and not has_s and has_r and _in(r, _ES_419):
        return Parent(Lang("es"), None, Region("419"))
    if l == "pt" and not has_s and has_r and _in(r, _PT_PT):
        return Parent(Lang("pt"), None, Region("PT"))
    if l == "hi" and has_s and s == "Latn" and not has_r:
        return Parent(Lang("en"), None, Region("IN"))
    if l == "ht" and not has_s and not has_r:
        return Parent(Lang("fr"), None, Region("HT"))
    if (l == "nb" or l == "nn") and not has_s and not has_r:
        return Parent(Lang("no"), None, None)
    if l == "no" and not has_s and has_r and r == "NO":
        return Parent(Lang("no"), None, None)
    if l == "und" and has_s and (s == "Hans" or s == "Hant") and not has_r:
        return Parent(lang_und(), Script("Hani"), None)
    if l == "zh" and has_s and s == "Hant" and has_r and r == "MO":
        return Parent(Lang("zh"), Script("Hant"), Region("HK"))
    return None


def _emit_tag(lang: Lang, script: Optional[Script], region: Optional[Region]) -> String:
    var out = lang.text
    if script:
        out += "-" + script.value().text
    if region:
        out += "-" + region.value().text
    return out


def _script_eq(a: Optional[Script], b: Optional[Script]) -> Bool:
    if a:
        if b:
            return a.value().text == b.value().text
        return False
    if b:
        return False
    return True


def _lang_default_script(lang: Lang) -> Optional[Script]:
    var d = get_l(lang)
    if d:
        return Optional[Script](d.value().script.copy())
    return None


def _default_script(lang: Lang, region: Optional[Region]) -> Optional[Script]:
    if region:
        var s = get_lr(lang, region.value())
        if s:
            return s^
    return _lang_default_script(lang)


def fallback_chain(id: LocaleId) -> List[String]:
    """This locale's CLDR language-priority fallback chain (ending with `und`), stripping the implied
    script first and honoring explicit CLDR `parentLocales`."""
    var out = List[String]()
    var lang = id.language.copy()
    var script = id.script.copy()
    var region = id.region.copy()

    var default_script = _default_script(lang, region)
    if _script_eq(script, default_script):
        script = None
    var max_script = script.copy() if script else default_script.copy()

    for _ in range(16):
        out.append(_emit_tag(lang, script, region))
        if lang.text == "und" and not script and not region:
            break
        var parent = parent_override(lang, script, region)
        if parent:
            var p = parent.value().copy()
            lang = p.lang.copy()
            script = p.script.copy()
            region = p.region.copy()
            continue
        if region:
            var lang_default = _lang_default_script(lang)
            script = max_script.copy() if not _script_eq(lang_default, max_script) else Optional[Script](None)
            region = None
            continue
        lang = lang_und()
        script = None
    return out^


def plural_fallback_chain(id: LocaleId) -> List[String]:
    """This locale's language-first CLDR plural fallback chain.

    CLDR plural rules are keyed by base language (with only regional/script exceptions such as
    `pt-PT` and `kok-Latn`), so non-default scripts such as `sr-Latn` or `sr-ME` fall back to
    their base language (`sr`) instead of jumping straight to `und`."""
    var out = List[String]()
    var lang = id.language.copy()
    var script = id.script.copy()
    var region = id.region.copy()

    var default_script = _default_script(lang, region)
    if _script_eq(script, default_script):
        script = None
    var max_script = script.copy() if script else default_script.copy()

    for _ in range(8):
        out.append(_emit_tag(lang, script, region))
        var parent = parent_override(lang, script, region)
        if parent and parent.value().lang.text == lang.text:
            var p = parent.value().copy()
            script = p.script.copy()
            region = p.region.copy()
            continue
        if region:
            var lang_default = _lang_default_script(lang)
            script = max_script.copy() if not _script_eq(lang_default, max_script) else Optional[Script](None)
            region = None
            continue
        if script:
            script = None
            continue
        break

    var top = parent_override(lang, None, None)
    if top:
        var p = top.value().copy()
        var sub = LocaleId(p.lang.copy(), p.script.copy(), p.region.copy(), None)
        for t in fallback_chain(sub):
            out.append(t)
    elif lang.text != "und":
        out.append("und")
    return out^
