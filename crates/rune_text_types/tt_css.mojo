# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/css.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CSS font properties. Optional list items preserve per-entry parse failures."""
from std.ffi import external_call
from std.math import isfinite
from std.memory import Pointer
from std.sys.info import CompilationTarget
from rune_text_types.engine_types import ByteTag, Feature, Variation
from rune_text_types.tt_locale import GenericFamily
from rune_text_types.tt_segmenter import _is_whitespace
from rune_text_types.tt_span import SpanStyle, push_feature
from rune_unicode.utf8 import cp_at, prev_cp_start, push_cp, utf8_len


union FontFamilyName(Copyable):
    case Named(String)
    case Generic(GenericFamily)

    @staticmethod
    def named(name: String) -> FontFamilyName:
        return FontFamilyName.Named(name.copy())

    @staticmethod
    def parse_css_list(input: String) -> List[Optional[FontFamilyName]]:
        var out = List[Optional[FontFamilyName]]()
        for entry in _split_entries(input):
            out.append(_parse_family_entry(entry))
        return out^


def _ascii_lower(text: String) -> String:
    var out = String()
    var bytes = text.as_bytes()
    var at = 0
    while at < len(bytes):
        var cp = cp_at(bytes, at)
        push_cp(out, cp + 32 if 65 <= cp <= 90 else cp)
        at += utf8_len(bytes[at])
    return out^


def parse_generic_family(ident: String) -> Optional[GenericFamily]:
    match _ascii_lower(ident):
        case "serif":
            return GenericFamily.Serif
        case "sans-serif":
            return GenericFamily.SansSerif
        case "monospace":
            return GenericFamily.Monospace
        case "cursive":
            return GenericFamily.Cursive
        case "fantasy":
            return GenericFamily.Fantasy
        case "system-ui":
            return GenericFamily.SystemUi
        case "ui-serif":
            return GenericFamily.UiSerif
        case "ui-sans-serif":
            return GenericFamily.UiSansSerif
        case "ui-monospace":
            return GenericFamily.UiMonospace
        case "ui-rounded":
            return GenericFamily.UiRounded
        case "emoji":
            return GenericFamily.Emoji
        case "math":
            return GenericFamily.Math
        case "fangsong":
            return GenericFamily.FangSong
        case _:
            return None


def _newline(byte: UInt8) -> Bool:
    return byte == 0x0A or byte == 0x0D or byte == 0x0C


def _is_css_ws(byte: UInt8) -> Bool:
    return byte == 0x20 or byte == 0x09 or _newline(byte)


def _skip_ws(bytes: Span[UInt8, _], start: Int) -> Int:
    var at = start
    while at < len(bytes) and _is_css_ws(bytes[at]):
        at += 1
    return at


def _digit(byte: UInt8) -> Bool:
    return 48 <= byte <= 57


def _hex(byte: UInt8) -> Int:
    if _digit(byte):
        return Int(byte) - 48
    var lower = byte | 32
    if 97 <= lower <= 102:
        return Int(lower) - 87
    return -1


def _parse_css_escape(bytes: Span[UInt8, _], mut at: Int, mut out: String) -> Bool:
    if at >= len(bytes) or _newline(bytes[at]):
        return False
    if _hex(bytes[at]) < 0:
        push_cp(out, cp_at(bytes, at))
        at += utf8_len(bytes[at])
        return True
    var end = min(at + 6, len(bytes))
    var cp = UInt32(0)
    while at < end:
        var digit = _hex(bytes[at])
        if digit < 0:
            break
        cp = (cp << 4) | UInt32(digit)
        at += 1
    if at + 1 < len(bytes) and bytes[at] == 0x0D and bytes[at + 1] == 0x0A:
        at += 2
    elif at < len(bytes) and _is_css_ws(bytes[at]):
        at += 1
    if cp == 0 or cp > 0x10FFFF or (0xD800 <= cp <= 0xDFFF):
        cp = 0xFFFD
    push_cp(out, cp)
    return True


def _parse_quoted_string(bytes: Span[UInt8, _], mut at: Int) -> Optional[String]:
    if at == len(bytes):
        return None
    var quote = bytes[at]
    if quote != 34 and quote != 39:
        return None
    at += 1
    var out = String()
    while at < len(bytes):
        var byte = bytes[at]
        if byte == quote:
            at += 1
            return out^
        if _newline(byte):
            return None
        if byte != 92:
            push_cp(out, cp_at(bytes, at))
            at += utf8_len(byte)
            continue
        at += 1
        if at == len(bytes):
            return None
        if bytes[at] == 0x0D and at + 1 < len(bytes) and bytes[at + 1] == 0x0A:
            at += 2
        elif _newline(bytes[at]):
            at += 1
        elif not _parse_css_escape(bytes, at, out):
            return None
    return None


def _ident_start(byte: UInt8) -> Bool:
    var lower = byte | 32
    return 97 <= lower <= 122 or byte == 95 or byte >= 0x80


def _parse_ident(bytes: Span[UInt8, _], mut at: Int, allow_leading_digit: Bool) -> Optional[String]:
    var byte = bytes[at]
    if byte == 45:
        if at + 1 == len(bytes):
            return None
        var next_byte = bytes[at + 1]
        if next_byte != 92 and not _ident_start(next_byte):
            return None
    elif byte != 92 and not _ident_start(byte) and not (allow_leading_digit and _digit(byte)):
        return None
    var out = String()
    while at < len(bytes):
        byte = bytes[at]
        if byte == 92:
            at += 1
            if not _parse_css_escape(bytes, at, out):
                return None
        elif _ident_start(byte) or _digit(byte) or byte == 45:
            push_cp(out, cp_at(bytes, at))
            at += utf8_len(byte)
        else:
            break
    return out^


def _parse_family_entry(entry: String) -> Optional[FontFamilyName]:
    var bytes = entry.as_bytes()
    var at = _skip_ws(bytes, 0)
    if at == len(bytes):
        return None
    if bytes[at] == 34 or bytes[at] == 39:
        var quoted = _parse_quoted_string(bytes, at)
        if not quoted or _skip_ws(bytes, at) != len(bytes):
            return None
        return FontFamilyName.Named(quoted.take())
    var first = _parse_ident(bytes, at, False)
    if not first:
        return None
    var name = first.take()
    at = _skip_ws(bytes, at)
    if at == len(bytes):
        var lower = _ascii_lower(name)
        match lower:
            case "initial" | "inherit" | "unset" | "default" | "revert" | "revert-layer":
                return None
            case _:
                pass
        var generic = parse_generic_family(lower)
        if generic:
            return FontFamilyName.Generic(generic.value())
    while at < len(bytes):
        var token = _parse_ident(bytes, at, True)
        if not token:
            return None
        name += " "
        name += token.take()
        at = _skip_ws(bytes, at)
    return FontFamilyName.Named(name^)


def _trim_whitespace[origin: ImmOrigin](bytes: Span[UInt8, origin]) -> Span[UInt8, origin]:
    var start = 0
    var end = len(bytes)
    while start < end and _is_whitespace(cp_at(bytes, start)):
        start += utf8_len(bytes[start])
    while start < end:
        var previous = prev_cp_start(bytes, end)
        if not _is_whitespace(cp_at(bytes, previous)):
            break
        end = previous
    return bytes[start:end]


def _split_entries(input: String) -> List[String]:
    var out = List[String]()
    if len(_trim_whitespace(input.as_bytes())) == 0:
        return out^
    var bytes = input.as_bytes()
    var quote = UInt8(0)
    var start = 0
    var at = 0
    while at < len(bytes):
        var byte = bytes[at]
        if byte == 92:
            at += 1
            if at < len(bytes):
                at += utf8_len(bytes[at])
            continue
        if quote != 0:
            if byte == quote:
                quote = 0
        elif byte == 34 or byte == 39:
            quote = byte
        elif byte == 44:
            out.append(String(unsafe_from_utf8=bytes[start:at]))
            start = at + 1
        at += 1
    out.append(String(unsafe_from_utf8=bytes[start:]))
    return out^


def _parse_tag(bytes: Span[UInt8, _], mut at: Int) -> Optional[ByteTag]:
    var raw = _parse_quoted_string(bytes, at)
    if not raw:
        return None
    var tag = raw.take()
    var tb = tag.as_bytes()
    if len(tb) != 4:
        return None
    for byte in tb:
        if byte < 0x20 or byte > 0x7E:
            return None
    return ByteTag(tb[0], tb[1], tb[2], tb[3])


def _single_token_end(bytes: Span[UInt8, _], start: Int) -> Optional[Int]:
    var end = start
    while end < len(bytes) and not _is_css_ws(bytes[end]):
        end += 1
    if _skip_ws(bytes, end) != len(bytes):
        return None
    return end


def _parse_feature_entry(entry: String) -> Optional[Feature]:
    var bytes = entry.as_bytes()
    var at = _skip_ws(bytes, 0)
    var tag = _parse_tag(bytes, at)
    if not tag:
        return None
    at = _skip_ws(bytes, at)
    if at == len(bytes):
        return Feature(tag.value(), 1)
    var end = _single_token_end(bytes, at)
    if not end:
        return None
    var token = _ascii_lower(String(unsafe_from_utf8=bytes[at : end.value()]))
    if token == "on":
        return Feature(tag.value(), 1)
    if token == "off":
        return Feature(tag.value(), 0)
    var value = 0
    for byte in token.as_bytes():
        if not _digit(byte):
            return None
        value = value * 10 + Int(byte) - 48
        if value > 65535:
            return None
    return Feature(tag.value(), UInt16(value))


def _valid_decimal(bytes: Span[UInt8, _]) -> Bool:
    var at = 0
    if bytes[at] == 43 or bytes[at] == 45:
        at += 1
    var start = at
    while at < len(bytes) and _digit(bytes[at]):
        at += 1
    var digits = at - start
    if at < len(bytes) and bytes[at] == 46:
        at += 1
        start = at
        while at < len(bytes) and _digit(bytes[at]):
            at += 1
        digits += at - start
    if digits == 0:
        return False
    if at < len(bytes) and (bytes[at] == 69 or bytes[at] == 101):
        at += 1
        if at < len(bytes) and (bytes[at] == 43 or bytes[at] == 45):
            at += 1
        start = at
        while at < len(bytes) and _digit(bytes[at]):
            at += 1
        if at == start:
            return False
    return at == len(bytes)


def _parse_variation_entry(entry: String) -> Optional[Variation]:
    var bytes = entry.as_bytes()
    var at = _skip_ws(bytes, 0)
    var tag = _parse_tag(bytes, at)
    if not tag:
        return None
    at = _skip_ws(bytes, at)
    if at == len(bytes):
        return None
    var end = _single_token_end(bytes, at)
    if not end:
        return None
    var token = bytes[at : end.value()]
    if not _valid_decimal(token):
        return None
    var c_number = List[UInt8](capacity=len(token) + 1)
    for byte in token:
        c_number.append(byte)
    c_number.append(0)
    # CSS decimal points are independent of the process locale.
    comptime numeric_mask = 1 << (4 if CompilationTarget.is_macos() else 1)
    var c_locale: SIMD[DType.uint8, 2] = [67, 0]
    var locale = external_call["newlocale", UInt](
        Int32(numeric_mask), Pointer(to=c_locale), UInt(0)
    )
    if locale == 0:
        return None
    var value = external_call["strtof_l", Float32](c_number.unsafe_ptr(), UInt(0), locale)
    external_call["freelocale", NoneType](locale)
    if not isfinite(value):
        return None
    return Variation(tag.value(), value)


def parse_css_feature_list(input: String) -> List[Optional[Feature]]:
    var out = List[Optional[Feature]]()
    if _ascii_lower(String(unsafe_from_utf8=_trim_whitespace(input.as_bytes()))) == "normal":
        return out^
    for entry in _split_entries(input):
        out.append(_parse_feature_entry(entry))
    return out^


def parse_css_variation_list(input: String) -> List[Optional[Variation]]:
    var out = List[Optional[Variation]]()
    if _ascii_lower(String(unsafe_from_utf8=_trim_whitespace(input.as_bytes()))) == "normal":
        return out^
    for entry in _split_entries(input):
        out.append(_parse_variation_entry(entry))
    return out^


def parse_css_features(css: String) -> List[Feature]:
    var out = List[Feature]()
    for entry in parse_css_feature_list(css):
        if entry:
            var feature = entry.value()
            push_feature(out, feature.tag, feature.value)
    return out^


def features_css(var style: SpanStyle, css: String) -> SpanStyle:
    return style^.features(parse_css_features(css))
