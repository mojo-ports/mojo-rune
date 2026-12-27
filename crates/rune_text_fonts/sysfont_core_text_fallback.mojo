# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/{core_text,apple_names}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call

from rune_text_fonts.sysfont_chinese import ChineseFallbacks, cjk_candidates
from rune_text_fonts.sysfont_core_text import CFRef, UTF8, _OwnedCF, _Pool, _append_unique, _key, _path, family_files
from rune_text_fonts.sysfont_core_text_cascade import CascadeFont, _family_name, cascade_fonts, stand_in
from rune_text_fonts.sysfont_core_text_character import fallback_font_for_char
from rune_text_fonts.sysfont_core_text_chinese import _has_supported_outlines, chinese_family_paths, is_pingfang
from rune_text_fonts.sysfont_core_text_public_family import PublicFamilyCache


@fieldwise_init
struct _Lookup(Copyable, ImplicitlyCopyable):
    var base: CFRef
    var language: CFRef


def _replacement_files(mut lookup: _Lookup, name: String) -> List[String]:
    return chinese_family_paths(name)


def _build_cascade(mut lookup: _Lookup) -> List[CascadeFont]:
    return cascade_fonts(lookup.base, lookup.language)


def _is_last_resort(family: String) -> Bool:
    var first = 0
    var bytes = family.as_bytes()
    while first < len(bytes) and bytes[first] == 46:
        first += 1
    return String(family[byte=first:]) == "LastResort"


def _skip(family: String, path: String, base_name: String, base_path: String, seen: List[String]) -> Bool:
    if family:
        return family == base_name or _is_last_resort(family) or family in seen
    return not path or path == base_path


struct CoreTextFallback(Movable):
    """Resolves system fallback files and keeps CoreText's expensive fallback queries cached."""

    var _chinese: ChineseFallbacks[CascadeFont]
    var _public_families: PublicFamilyCache

    def __init__(out self):
        self._chinese = ChineseFallbacks[CascadeFont]()
        self._public_families = PublicFamilyCache()

    def rest(mut self):
        var pool = _Pool()
        self._chinese = ChineseFallbacks[CascadeFont]()
        self._public_families = PublicFamilyCache()
        pool^.close()

    def fallback_family_files(mut self, chars: List[UInt32], locale: Optional[String]) -> List[String]:
        var pool = _Pool()
        var base = _OwnedCF(external_call["CTFontCreateUIFontForLanguage", CFRef](UInt32(2), Float64(0), UInt(0)))
        var language = _OwnedCF(0)
        if locale:
            var bytes = locale.value().as_bytes()
            language = _OwnedCF(external_call["CFStringCreateWithBytes", CFRef](
                UInt(0), bytes.unsafe_ptr(), len(bytes), UTF8, False
            ))
        var paths = self._fallback_for_base(_Lookup(base.ref_, language.ref_), chars, locale)
        language^.close()
        base^.close()
        pool^.close()
        return paths^

    def _fallback_for_base(
        mut self, var lookup: _Lookup, chars: List[UInt32], locale: Optional[String]
    ) -> List[String]:
        var paths = List[String]()
        if not lookup.base:
            return paths^
        var families = List[String]()
        var seen = List[String]()
        var family_key = _key("kCTFontFamilyNameAttribute")
        var url_key = _key("kCTFontURLAttribute")
        var base_name = _family_name(lookup.base, family_key)
        var base_path = _path["CTFontCopyAttribute"](lookup.base, url_key)
        for ch in chars:
            var font = fallback_font_for_char(lookup.base, ch, lookup.language)
            if not font.ref_:
                font^.close()
                continue
            var family = _family_name(font.ref_, family_key)
            var path = _path["CTFontCopyAttribute"](font.ref_, url_key)
            if _skip(family, path, base_name, base_path, seen):
                font^.close()
                continue
            if is_pingfang(family, path) and not _has_supported_outlines(font.ref_):
                var files = self._chinese.family(cjk_candidates(family, locale), lookup, _replacement_files)
                if files:
                    if family:
                        seen.append(family^)
                    for file in files.value():
                        _append_unique(paths, file.copy())
                    font^.close()
                    continue

                # Cascade resolution is character-specific even within one raw family.
                var cascade = self._chinese.cascade(locale, lookup, _build_cascade)
                font^.close()
                font = stand_in(cascade, ch)
                family = _family_name(font.ref_, family_key)
                path = _path["CTFontCopyAttribute"](font.ref_, url_key)
                if _skip(family, path, base_name, base_path, seen):
                    font^.close()
                    continue
            if not family:
                _append_unique(paths, path^)
                font^.close()
                continue

            seen.append(family.copy())
            if family.startswith("."):
                family = self._public_families.public_family(font.ref_).or_else(family)
            font^.close()
            if family == base_name or family in families:
                continue
            _append_unique(paths, path^)
            if not family.startswith("."):
                for sibling in family_files([family.copy()]):
                    _append_unique(paths, sibling.copy())
            families.append(family^)
        return paths^
