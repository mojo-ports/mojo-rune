# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.ffi import external_call

from rune_text_fonts.sysfont_core_text import CFRef, UTF8, _OwnedCF, _Pool, _attribute, _key, _path, _string


@fieldwise_init
struct CoreTextFallbackFace(Copyable):
    var family: String
    var path: String


def fallback_font_for_char(base: CFRef, ch: UInt32, language: CFRef) -> _OwnedCF:
    """Returns a retained CoreText font for one Unicode scalar."""
    if not base or ch > 0x10FFFF or 0xD800 <= ch <= 0xDFFF:
        return _OwnedCF(0)
    var units = List[UInt16](capacity=2)
    if ch < 0x10000:
        units.append(UInt16(ch))
    else:
        var supplementary = ch - 0x10000
        units.append(UInt16(0xD800 + (supplementary >> 10)))
        units.append(UInt16(0xDC00 + (supplementary & 0x3FF)))
    var length = len(units)
    var text = _OwnedCF(external_call["CFStringCreateWithCharacters", CFRef](
        UInt(0), units.unsafe_ptr(), length
    ))
    var font = _OwnedCF(0)
    if text.ref_:
        # On 64-bit macOS, CFRange's two CFIndex members occupy consecutive
        # integer argument registers, followed by the nullable language.
        font = _OwnedCF(external_call["CTFontCreateForStringWithLanguage", CFRef](
            base, text.ref_, Int(0), length, language
        ))
    text^.close()
    return font^


def fallback_face_for_char(ch: UInt32, locale: Optional[String]) -> Optional[CoreTextFallbackFace]:
    """Resolves one character against the system UI font before fallback policy is applied."""
    var pool = _Pool()
    var base = _OwnedCF(external_call["CTFontCreateUIFontForLanguage", CFRef](UInt32(2), Float64(0), UInt(0)))
    var language = _OwnedCF(0)
    if locale:
        var bytes = locale.value().as_bytes()
        language = _OwnedCF(external_call["CFStringCreateWithBytes", CFRef](
            UInt(0), bytes.unsafe_ptr(), len(bytes), UTF8, False
        ))
    var font = fallback_font_for_char(base.ref_, ch, language.ref_)
    var face = Optional[CoreTextFallbackFace]()
    if font.ref_:
        var attr = _attribute["CTFontCopyAttribute"](font.ref_, _key("kCTFontFamilyNameAttribute"))
        var family = _string(attr.ref_)
        attr^.close()
        var path = _path["CTFontCopyAttribute"](font.ref_, _key("kCTFontURLAttribute"))
        face = CoreTextFallbackFace(family^, path^)
    font^.close()
    language^.close()
    base^.close()
    pool^.close()
    return face^
