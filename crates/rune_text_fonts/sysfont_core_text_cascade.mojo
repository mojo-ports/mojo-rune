# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call

from rune_text_fonts.sysfont_core_text import (
    CFRef, UTF8, _OwnedCF, _Pool, _array_len, _attribute, _is_type, _item, _key, _path, _string,
)
from rune_text_fonts.sysfont_core_text_chinese import _has_supported_outlines, is_pingfang


def _retain(ref_: CFRef) -> CFRef:
    return external_call["CFRetain", CFRef](ref_) if ref_ else CFRef(0)


struct CascadeFont(Copyable):
    """Owns a cascade font and, for a role, the base font with that one-entry cascade."""

    var font: CFRef
    var via: CFRef

    def __init__(out self, font: CFRef, via: CFRef):
        self.font = _retain(font)
        self.via = _retain(via)

    def __init__(out self, *, copy: Self):
        self.font = _retain(copy.font)
        self.via = _retain(copy.via)

    def __deinit__(deinit self):
        if self.font:
            external_call["CFRelease", NoneType](self.font)
        if self.via:
            external_call["CFRelease", NoneType](self.via)


def _callbacks[name: StaticString]() -> CFRef:
    var symbol = String(name + "\0")
    return external_call["dlsym", CFRef](Int(-2), symbol.as_bytes().unsafe_ptr())


def _singleton(value: CFRef) -> _OwnedCF:
    var values: List[CFRef] = [value]
    return _OwnedCF(external_call["CFArrayCreate", CFRef](
        UInt(0), values.unsafe_ptr(), Int(1), _callbacks["kCFTypeArrayCallBacks"]()
    ))


def _role_font(base: CFRef, descriptor: CFRef, key: CFRef) -> _OwnedCF:
    var roles = _singleton(descriptor)
    var result = _OwnedCF(0)
    if roles.ref_ and key:
        var keys: List[CFRef] = [key]
        var values: List[CFRef] = [roles.ref_]
        var attrs = _OwnedCF(external_call["CFDictionaryCreate", CFRef](
            UInt(0), keys.unsafe_ptr(), values.unsafe_ptr(), Int(1),
            _callbacks["kCFTypeDictionaryKeyCallBacks"](),
            _callbacks["kCFTypeDictionaryValueCallBacks"](),
        ))
        if attrs.ref_:
            var desc = _OwnedCF(external_call["CTFontDescriptorCreateWithAttributes", CFRef](attrs.ref_))
            if desc.ref_:
                result = _OwnedCF(external_call["CTFontCreateCopyWithAttributes", CFRef](
                    base, Float64(0), UInt(0), desc.ref_
                ))
            desc^.close()
        attrs^.close()
    roles^.close()
    return result^


def _family_name(font: CFRef, key: CFRef) -> String:
    var attr = _attribute["CTFontCopyAttribute"](font, key)
    var name = _string(attr.ref_)
    attr^.close()
    return name^


def cascade_fonts(base: CFRef, language: CFRef) -> List[CascadeFont]:
    """Builds the base font's ordered cascade for a nullable CFString language."""
    var fonts = List[CascadeFont]()
    if not base:
        return fonts^
    var languages = _singleton(language) if language else _OwnedCF(0)
    var list = _OwnedCF(external_call["CTFontCopyDefaultCascadeListForLanguages", CFRef](base, languages.ref_))
    languages^.close()
    var family_key = _key("kCTFontFamilyNameAttribute")
    var url_key = _key("kCTFontURLAttribute")
    var cascade_key = _key("kCTFontCascadeListAttribute")
    for i in range(_array_len(list.ref_)):
        var descriptor = _item(list.ref_, i)
        if not _is_type["CTFontDescriptorGetTypeID"](descriptor):
            continue
        var font = _OwnedCF(external_call["CTFontCreateWithFontDescriptor", CFRef](descriptor, Float64(0), UInt(0)))
        if not font.ref_:
            font^.close()
            continue
        var family = _family_name(font.ref_, family_key)
        var path = _path["CTFontCopyAttribute"](font.ref_, url_key)
        if not is_pingfang(family, path) or _has_supported_outlines(font.ref_):
            var via = _OwnedCF(0) if path else _role_font(base, descriptor, cascade_key)
            if path or via.ref_:
                fonts.append(CascadeFont(font.ref_, via.ref_))
            via^.close()
        font^.close()
    list^.close()
    return fonts^


def cascade_fonts_for_locale(locale: Optional[String]) -> List[CascadeFont]:
    var pool = _Pool()
    var base = _OwnedCF(external_call["CTFontCreateUIFontForLanguage", CFRef](UInt32(2), Float64(0), UInt(0)))
    var language = _OwnedCF(0)
    if locale:
        var bytes = locale.value().as_bytes()
        language = _OwnedCF(external_call["CFStringCreateWithBytes", CFRef](
            UInt(0), bytes.unsafe_ptr(), len(bytes), UTF8, False
        ))
    var result = cascade_fonts(base.ref_, language.ref_)
    language^.close()
    base^.close()
    pool^.close()
    return result^


def stand_in(fonts: List[CascadeFont], ch: UInt32) -> _OwnedCF:
    """Returns a retained font for the first eligible cascade entry covering the scalar."""
    if ch > 0x10FFFF or 0xD800 <= ch <= 0xDFFF:
        return _OwnedCF(0)
    var units = List[UInt16](capacity=2)
    if ch < 0x10000:
        units.append(UInt16(ch))
    else:
        var supplementary = ch - 0x10000
        units.append(UInt16(0xD800 + (supplementary >> 10)))
        units.append(UInt16(0xDC00 + (supplementary & 0x3FF)))
    var count = len(units)
    var glyphs: List[UInt16] = [0, 0]
    var family_key = _key("kCTFontFamilyNameAttribute")
    var url_key = _key("kCTFontURLAttribute")
    for entry in fonts:
        if not external_call["CTFontGetGlyphsForCharacters", Bool](
            entry.font, units.unsafe_ptr(), glyphs.unsafe_ptr(), count
        ):
            continue
        var font = _OwnedCF(0)
        if entry.via:
            var text = _OwnedCF(external_call["CFStringCreateWithCharacters", CFRef](
                UInt(0), units.unsafe_ptr(), count
            ))
            if text.ref_:
                # CFRange occupies two integer argument registers on 64-bit macOS.
                font = _OwnedCF(external_call["CTFontCreateForString", CFRef](entry.via, text.ref_, Int(0), count))
            text^.close()
        else:
            font = _OwnedCF(_retain(entry.font))
        if font.ref_:
            var path = _path["CTFontCopyAttribute"](font.ref_, url_key)
            var family = _family_name(font.ref_, family_key)
            var first = 0
            var bytes = family.as_bytes()
            while first < len(bytes) and bytes[first] == 46:
                first += 1
            if path and String(family[byte=first:]) != "LastResort":
                if not is_pingfang(family, path) or _has_supported_outlines(font.ref_):
                    return font^
        font^.close()
    return _OwnedCF(0)
