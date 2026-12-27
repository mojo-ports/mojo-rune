# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/mime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

comptime MIME_TEXT_UTF8 = "text/plain;charset=utf-8"
comptime MIME_TEXT_PLAIN = "text/plain"
comptime MIME_HTML = "text/html"
comptime MIME_RTF = "text/rtf"
comptime MIME_PNG = "image/png"
comptime MIME_URI_LIST = "text/uri-list"
comptime UTI_URL = "public.url"
comptime UTI_URL_NAME = "public.url-name"


def apple_uti_to_mime(uti: String) -> String:
    if uti == "public.utf8-plain-text" or uti == "public.plain-text" or uti == "public.text":
        return MIME_TEXT_UTF8
    if uti == "public.html":
        return MIME_HTML
    if uti == "public.rtf":
        return MIME_RTF
    if uti == "public.png" or uti == "public.jpeg" or uti == "public.heic" or uti == "com.compuserve.gif" or uti == "public.tiff":
        return MIME_PNG
    if uti == "public.file-url" or uti == UTI_URL:
        return MIME_URI_LIST
    return uti.copy()


def _ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _trim(s: String) -> String:
    var bytes = s.as_bytes()
    var lo = 0
    var hi = len(bytes)
    while lo < hi and _ws(bytes[lo]):
        lo += 1
    while hi > lo and _ws(bytes[hi - 1]):
        hi -= 1
    return String(StringSpan(unsafe_from_utf8=bytes[lo:hi]))


def _lower(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


def _ascii_equal(a: String, b: String) -> Bool:
    var lhs = a.as_bytes()
    var rhs = b.as_bytes()
    if len(lhs) != len(rhs):
        return False
    for i in range(len(lhs)):
        if _lower(lhs[i]) != _lower(rhs[i]):
            return False
    return True


def media_type(mime: String) -> String:
    var bytes = mime.as_bytes()
    var end = 0
    while end < len(bytes) and bytes[end] != 59:
        end += 1
    return _trim(String(StringSpan(unsafe_from_utf8=bytes[:end])))


enum _ParamState(Copyable, ImplicitlyCopyable, Equatable):
    case Key
    case ValueStart
    case Quoted
    case Escaped
    case Unquoted


def charset(mime: String) -> Optional[String]:
    var bytes = mime.as_bytes()
    var end = 0
    while end < len(bytes) and bytes[end] != 59:
        end += 1
    end += 1
    while end < len(bytes):
        var start = end
        var equals = -1
        var state = _ParamState.Key
        while end < len(bytes):
            var b = bytes[end]
            if state == _ParamState.Escaped:
                state = _ParamState.Quoted
            elif state == _ParamState.Quoted:
                if b == 92:
                    state = _ParamState.Escaped
                elif b == 34:
                    state = _ParamState.Unquoted
            elif b == 59:
                break
            elif state == _ParamState.Key and b == 61:
                equals = end
                state = _ParamState.ValueStart
            elif state == _ParamState.ValueStart:
                if b == 34:
                    state = _ParamState.Quoted
                elif not _ws(b):
                    state = _ParamState.Unquoted
            end += 1
        if equals >= 0:
            var key = _trim(String(StringSpan(unsafe_from_utf8=bytes[start:equals])))
            if _ascii_equal(key, "charset"):
                var value = _trim(String(StringSpan(unsafe_from_utf8=bytes[equals + 1:end])))
                var value_bytes = value.as_bytes()
                var size = len(value_bytes)
                if size >= 2 and value_bytes[0] == 34 and value_bytes[size - 1] == 34:
                    return String(StringSpan(unsafe_from_utf8=value_bytes[1:size - 1]))
                return value.copy()
        end += 1
    return None


def is_utf8_text_alias(mime: String) -> Bool:
    if not _ascii_equal(media_type(mime), MIME_TEXT_PLAIN):
        return False
    var cs = charset(mime)
    return Bool(cs) and _ascii_equal(cs.value(), "utf-8")


def is_plain_text(mime: String) -> Bool:
    var trimmed = _trim(mime)
    return (_ascii_equal(trimmed, "UTF8_STRING") or _ascii_equal(trimmed, "STRING")
        or _ascii_equal(trimmed, "TEXT") or is_utf8_text_alias(trimmed)
        or (_ascii_equal(media_type(trimmed), MIME_TEXT_PLAIN) and not charset(trimmed)))


def _alias_rank(mime: String) -> Int:
    if is_utf8_text_alias(mime):
        return 0
    if _ascii_equal(mime, "UTF8_STRING"):
        return 1
    if _ascii_equal(mime, MIME_TEXT_PLAIN):
        return 2
    if _ascii_equal(mime, "STRING"):
        return 3
    if _ascii_equal(mime, "TEXT"):
        return 4
    if _ascii_equal(media_type(mime), MIME_TEXT_PLAIN) and not charset(mime):
        return 5
    return 6


def match_offered(offered: List[String], requested: String) -> Optional[String]:
    var plain = is_plain_text(requested)
    var best = Optional[String]()
    var best_rank = 6
    for i in range(len(offered)):
        if offered[i] == requested:
            return offered[i].copy()
        if plain:
            var rank = _alias_rank(offered[i])
            if rank < best_rank:
                best = offered[i].copy()
                best_rank = rank
    return best
