# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/family_names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve CSS font-family lists and system slots against the registered families (native branch:
`ui-monospace` is expanded to the installed system monospace families, never preserved)."""
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import GenericFamily
from rune_text_fonts.collection import FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.fonts_scripts import css_or_named
from rune_text_fonts.fonts_util import eq_ignore_ascii_case


def _is_ui_mono(f: FontFamilyName) -> Bool:
    match f:
        case FontFamilyName.Generic(g):
            return g == GenericFamily.UiMonospace
        case _:
            return False


def names_system_mono(list: String) -> Bool:
    for f in FontFamilyName.parse_css_list(list):
        if f and _is_ui_mono(f.value()):
            return True
    return False


def named_list_uses_system_mono(list: String) -> Bool:
    """A `Family::Named` CSS list (containing a comma) naming unquoted `ui-monospace`."""
    if not ("," in list):
        return False
    var b = list.as_bytes()
    var needle = "ui-monospace".as_bytes()
    var found = False
    if len(b) >= len(needle):
        for i in range(len(b) - len(needle) + 1):
            var ok = True
            for j in range(len(needle)):
                var p = b[i + j]
                if p >= 65 and p <= 90:
                    p += 32
                if p != needle[j]:
                    ok = False
                    break
            if ok:
                found = True
                break
    return found and names_system_mono(list)


struct ParsedLists(Copyable):
    """Memo of `FontFamilyName::parse_css_list` (the same few slot strings are parsed on every
    primary-font / resolved-family query); kept on the owning `FontState`."""

    var map: Dict[String, List[FontFamilyName]]

    def __init__(out self):
        self.map = Dict[String, List[FontFamilyName]]()

    def parse(mut self, list: String) -> List[FontFamilyName]:
        var hit = self.map.get(list)
        if hit:
            return hit.value().copy()
        var out = List[FontFamilyName]()
        for f in FontFamilyName.parse_css_list(list):
            if f:
                out.append(f.value().copy())
        if len(self.map) >= 256:
            self.map.clear()
        self.map[list] = out.copy()
        return out^


struct Expanded(Copyable):
    var out: List[FontFamilyName]
    var saw: Bool

    def __init__(out self, var out_: List[FontFamilyName], saw: Bool):
        self.out = out_^
        self.saw = saw


def expand_ui_monospace(list: String, system_mono: List[String]) -> Expanded:
    var cache = ParsedLists()
    return expand_ui_monospace_cached(cache, list, system_mono)


def expand_ui_monospace_cached(mut cache: ParsedLists, list: String, system_mono: List[String]) -> Expanded:
    var saw = False
    var out = List[FontFamilyName]()
    for f in cache.parse(list):
        if _is_ui_mono(f):
            saw = True
            for name in system_mono:
                out.append(FontFamilyName.named(name))
        else:
            out.append(f.copy())
    return Expanded(out^, saw)


def family_list_for(
    list: String, system_mono: List[String], sans: String, has_platform_face: Bool
) -> List[FontFamilyName]:
    var cache = ParsedLists()
    return family_list_for_cached(cache, list, system_mono, sans, has_platform_face)


def family_list_for_cached(
    mut cache: ParsedLists, list: String, system_mono: List[String], sans: String, has_platform_face: Bool
) -> List[FontFamilyName]:
    """`family_list`; with `has_platform_face` (browser `wasm32`) `ui-monospace` is preserved as the
    generic for the browser to resolve instead of expanding to the system monospace families."""
    if has_platform_face:
        return cache.parse(list)
    var e = expand_ui_monospace_cached(cache, list, system_mono)
    var out = e.out.copy()
    if e.saw:
        var has_named = False
        for f in out:
            match f:
                case FontFamilyName.Named(_):
                    has_named = True
                case _:
                    pass
        if not has_named:
            for f in cache.parse(sans):
                out.append(f.copy())
    return out^


def family_list_cached(mut cache: ParsedLists, list: String, system_mono: List[String], sans: String) -> List[FontFamilyName]:
    return family_list_for_cached(cache, list, system_mono, sans, False)


def named_list_cached(mut cache: ParsedLists, list: String, system_mono: List[String]) -> List[FontFamilyName]:
    if "," in list:
        return expand_ui_monospace_cached(cache, list, system_mono).out.copy()
    var out = List[FontFamilyName]()
    out.append(FontFamilyName.named(list))
    return out^


def family_list(list: String, system_mono: List[String], sans: String) -> List[FontFamilyName]:
    """`list` parsed with `ui-monospace` replaced by the installed system monospace families;
    when expansion leaves no named family, `sans` follows."""
    return family_list_for(list, system_mono, sans, False)


def named_list(list: String, system_mono: List[String]) -> List[FontFamilyName]:
    """`Family::Named`'s families: one literal name, or a CSS list when it has a comma."""
    if "," in list:
        return expand_ui_monospace(list, system_mono).out.copy()
    var out = List[FontFamilyName]()
    out.append(FontFamilyName.named(list))
    return out^


def present_families(collection: FontCollection, aliases: FamilyAliases, names: List[String]) -> List[String]:
    var out = List[String]()
    for n in names:
        if aliases.resolve_id(collection, n):
            out.append(n)
    return out^


def slot_resolves(collection: FontCollection, aliases: FamilyAliases, list: String) -> Bool:
    if names_system_mono(list):
        return True
    for f in css_or_named(list):
        match f:
            case FontFamilyName.Named(name):
                if aliases.resolve_id(collection, name):
                    return True
            case _:
                pass
    return False
