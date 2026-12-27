# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/icon/view_box.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resolve the geometry declared by a single SVG root wrapper."""
from std.ffi import external_call
from std.math import isfinite
from std.memory import Pointer
from std.sys.info import CompilationTarget
from rune_text_types.tt_css import _valid_decimal
from rune_text_types.tt_segmenter import _is_whitespace
from rune_unicode.utf8 import cp_at, cp_len

comptime MAX_VIEW_DIM: Float32 = 4096.0
comptime MAX_ROOT_ATTRS = 64
comptime ViewBox = SIMD[DType.float32, 4]


@fieldwise_init
struct SvgAttr[origin: ImmOrigin](Copyable, ImplicitlyCopyable):
    var name: StringSpan[Self.origin]
    var value: StringSpan[Self.origin]


@fieldwise_init
struct RootSvg[origin: ImmOrigin](Copyable):
    var attrs: List[SvgAttr[Self.origin]]


def _ascii_ws(byte: UInt8) -> Bool:
    return byte == 32 or byte == 9 or byte == 10 or byte == 12 or byte == 13


def _skip_ws(bytes: Span[UInt8, _], var pos: Int) -> Int:
    while pos < len(bytes) and _ascii_ws(bytes[pos]):
        pos += 1
    return pos


def _prefix(bytes: Span[UInt8, _], at: Int, prefix: StringSpan) -> Bool:
    var pattern = prefix.as_bytes()
    if at < 0 or len(bytes) - at < len(pattern):
        return False
    for i in range(len(pattern)):
        if bytes[at + i] != pattern[i]:
            return False
    return True


def _find(bytes: Span[UInt8, _], at: Int, pattern: StringSpan) -> Int:
    for i in range(at, len(bytes) - pattern.byte_length() + 1):
        if _prefix(bytes, i, pattern):
            return i
    return -1


def _quote(byte: UInt8) -> Bool:
    return byte == 34 or byte == 39


def skip_quoted(bytes: Span[UInt8, _], start: Int) -> Optional[Int]:
    if start < 0 or start >= len(bytes):
        return None
    var quote = bytes[start]
    for i in range(start + 1, len(bytes)):
        if bytes[i] == quote:
            return i + 1
    return None


def skip_markup_decl(bytes: Span[UInt8, _], var pos: Int) -> Optional[Int]:
    if pos < 0:
        return None
    while pos < len(bytes):
        var byte = bytes[pos]
        if _quote(byte):
            var end = skip_quoted(bytes, pos)
            if not end:
                return None
            pos = end.value()
        elif byte == 62:
            return pos + 1
        elif byte == 60:
            return None
        else:
            pos += 1
    return None


def skip_doctype(src: StringSpan, start: Int) -> Optional[Int]:
    var bytes = src.as_bytes()
    if not _prefix(bytes, start, "<!DOCTYPE"):
        return None
    var pos = start + 9
    if pos >= len(bytes) or not _ascii_ws(bytes[pos]):
        return None
    pos = _skip_ws(bytes, pos)
    if pos >= len(bytes):
        return None
    var first = bytes[pos]
    if first == 62 or first == 91 or first == 93 or first == 60 or _quote(first):
        return None
    while pos < len(bytes):
        var byte = bytes[pos]
        if _quote(byte):
            var end = skip_quoted(bytes, pos)
            if not end:
                return None
            pos = end.value()
        elif byte == 91:
            pos += 1
            break
        elif byte == 62:
            return pos + 1
        elif byte == 60:
            return None
        else:
            pos += 1
    while pos < len(bytes):
        var byte = bytes[pos]
        if byte == 93:
            pos = _skip_ws(bytes, pos + 1)
            if pos < len(bytes) and bytes[pos] == 62:
                return pos + 1
            return None
        if _prefix(bytes, pos, "<!--"):
            var end = _find(bytes, pos + 4, "-->")
            if end < 0:
                return None
            pos = end + 3
        elif _prefix(bytes, pos, "<?"):
            var end = _find(bytes, pos + 2, "?>")
            if end < 0:
                return None
            pos = end + 2
        elif _prefix(bytes, pos, "<!"):
            var end = skip_markup_decl(bytes, pos + 2)
            if not end:
                return None
            pos = end.value()
        elif byte == 60:
            return None
        elif _quote(byte):
            var end = skip_quoted(bytes, pos)
            if not end:
                return None
            pos = end.value()
        else:
            pos += 1
    return None


def _skip_misc(src: StringSpan, var pos: Int, allow_doctype: Bool) -> Optional[Int]:
    var bytes = src.as_bytes()
    var seen_doctype = False
    while True:
        pos = _skip_ws(bytes, pos)
        if _prefix(bytes, pos, "<!--"):
            var end = _find(bytes, pos + 4, "-->")
            if end < 0:
                return None
            pos = end + 3
        elif _prefix(bytes, pos, "<?"):
            var end = _find(bytes, pos + 2, "?>")
            if end < 0:
                return None
            pos = end + 2
        elif allow_doctype and not seen_doctype and _prefix(bytes, pos, "<!DOCTYPE"):
            var end = skip_doctype(src, pos)
            if not end:
                return None
            pos = end.value()
            seen_doctype = True
        elif _prefix(bytes, pos, "<!"):
            return None
        else:
            return pos


def _xml_name_start(cp: UInt32) -> Bool:
    return (
        65 <= cp <= 90 or cp == 95 or 97 <= cp <= 122 or cp == 58
        or 0xC0 <= cp <= 0xD6 or 0xD8 <= cp <= 0xF6 or 0xF8 <= cp <= 0x2FF
        or 0x370 <= cp <= 0x37D or 0x37F <= cp <= 0x1FFF or 0x200C <= cp <= 0x200D
        or 0x2070 <= cp <= 0x218F or 0x2C00 <= cp <= 0x2FEF or 0x3001 <= cp <= 0xD7FF
        or 0xF900 <= cp <= 0xFDCF or 0xFDF0 <= cp <= 0xFFFD or 0x10000 <= cp <= 0xEFFFF
    )


def _trimmed_svg_tag(bytes: Span[UInt8, _], var start: Int, end: Int) -> Bool:
    while start < end:
        var cp = cp_at(bytes, start)
        if not _is_whitespace(cp):
            break
        start += cp_len(cp)
    if end - start < 3 or not _prefix(bytes, start, "svg"):
        return False
    start += 3
    while start < end:
        var cp = cp_at(bytes, start)
        if not _is_whitespace(cp):
            return False
        start += cp_len(cp)
    return True


def _find_matching_svg_close(bytes: Span[UInt8, _], var pos: Int) -> Optional[Int]:
    var depth = 1
    while pos < len(bytes):
        pos = _find(bytes, pos, "<")
        if pos < 0:
            return None
        if _prefix(bytes, pos, "<!--"):
            var end = _find(bytes, pos + 4, "-->")
            if end < 0:
                return None
            pos = end + 3
            continue
        if _prefix(bytes, pos, "<![CDATA["):
            var end = _find(bytes, pos + 9, "]]>")
            if end < 0:
                return None
            pos = end + 3
            continue
        if _prefix(bytes, pos, "<?"):
            var end = _find(bytes, pos + 2, "?>")
            if end < 0:
                return None
            pos = end + 2
            continue
        if _prefix(bytes, pos, "<!"):
            return None
        if _prefix(bytes, pos, "</"):
            var end = _find(bytes, pos + 2, ">")
            if end < 0:
                return None
            if _trimmed_svg_tag(bytes, pos + 2, end):
                depth -= 1
                if depth == 0:
                    return end + 1
            pos = end + 1
            continue
        pos += 1
        if pos >= len(bytes) or not _xml_name_start(cp_at(bytes, pos)):
            continue
        var name_start = pos
        while pos < len(bytes) and not _ascii_ws(bytes[pos]) and bytes[pos] != 62 and bytes[pos] != 47:
            pos += 1
        var nested_svg = pos - name_start == 3 and _prefix(bytes, name_start, "svg")
        var self_closing = False
        while pos < len(bytes):
            var byte = bytes[pos]
            if _quote(byte):
                var end = skip_quoted(bytes, pos)
                if not end:
                    return None
                pos = end.value()
            elif _prefix(bytes, pos, "/>"):
                self_closing = True
                pos += 2
                break
            elif byte == 62:
                pos += 1
                break
            else:
                pos += 1
        if nested_svg and not self_closing:
            depth += 1
    return None


def parse_root_svg[o: ImmOrigin](body: StringSpan[o]) -> Optional[RootSvg[o]]:
    var bytes = body.as_bytes()
    var start = 3 if _prefix(bytes, 0, "\uFEFF") else 0
    var tag_start = _skip_misc(body, start, True)
    if not tag_start or not _prefix(bytes, tag_start.value(), "<svg"):
        return None
    var pos = tag_start.value() + 4
    if pos >= len(bytes) or not (_ascii_ws(bytes[pos]) or bytes[pos] == 62 or bytes[pos] == 47):
        return None
    var attrs = List[SvgAttr[o]]()
    var self_closing = False
    while True:
        pos = _skip_ws(bytes, pos)
        if pos == len(bytes):
            return None
        if bytes[pos] == 62:
            pos += 1
            break
        if bytes[pos] == 47:
            if not _prefix(bytes, pos, "/>"):
                return None
            pos += 2
            self_closing = True
            break
        var attr_start = pos
        while pos < len(bytes) and not _ascii_ws(bytes[pos]) and bytes[pos] != 61 and bytes[pos] != 62 and bytes[pos] != 47:
            pos += 1
        if pos == attr_start:
            return None
        var name = StringSpan(unsafe_from_utf8=bytes[attr_start:pos])
        pos = _skip_ws(bytes, pos)
        if pos >= len(bytes) or bytes[pos] != 61:
            return None
        pos = _skip_ws(bytes, pos + 1)
        if pos >= len(bytes) or not _quote(bytes[pos]):
            return None
        var end = skip_quoted(bytes, pos)
        if not end or len(attrs) >= MAX_ROOT_ATTRS:
            return None
        var value = StringSpan(unsafe_from_utf8=bytes[pos + 1:end.value() - 1])
        attrs.append(SvgAttr[o](name, value))
        pos = end.value()
    if not self_closing:
        var end = _find_matching_svg_close(bytes, pos)
        if not end:
            return None
        pos = end.value()
    var tail = _skip_misc(body, pos, False)
    if not tail or tail.value() != len(bytes):
        return None
    return RootSvg[o](attrs^)


def _parse_view_box_attr(bytes: Span[UInt8, _], locale: UInt) -> Optional[ViewBox]:
    var pos = 0
    var nums = ViewBox(0.0)
    var number = List[UInt8]()
    for slot in range(4):
        pos = _skip_ws(bytes, pos)
        if slot > 0 and pos < len(bytes) and bytes[pos] == 44:
            pos = _skip_ws(bytes, pos + 1)
        var start = pos
        while pos < len(bytes) and not _ascii_ws(bytes[pos]) and bytes[pos] != 44:
            pos += 1
        if pos == start or not _valid_decimal(bytes[start:pos]):
            return None
        number.clear()
        for i in range(start, pos):
            number.append(bytes[i])
        number.append(0)
        var v = external_call["strtof_l", Float32](number.unsafe_ptr(), UInt(0), locale)
        if not isfinite(v):
            return None
        nums[slot] = v
    if _skip_ws(bytes, pos) != len(bytes) or nums[2] <= 0 or nums[3] <= 0 or nums[2] > MAX_VIEW_DIM or nums[3] > MAX_VIEW_DIM:
        return None
    return nums


def parse_view_box_attr(raw: StringSpan) -> Optional[ViewBox]:
    comptime numeric_mask = 1 << (4 if CompilationTarget.is_macos() else 1)
    var c_locale: SIMD[DType.uint8, 2] = [67, 0]
    var locale = external_call["newlocale", UInt](
        Int32(numeric_mask), Pointer(to=c_locale), UInt(0)
    )
    if locale == 0:
        return None
    var parsed = _parse_view_box_attr(raw.as_bytes(), locale)
    external_call["freelocale", NoneType](locale)
    return parsed


def resolve(body: StringSpan, view: Float32) -> Optional[ViewBox]:
    var root = parse_root_svg(body)
    if root:
        for attr in root.value().attrs:
            if attr.name == "viewBox":
                return parse_view_box_attr(attr.value)
    if isfinite(view) and 0.0 < view <= MAX_VIEW_DIM:
        return ViewBox(0.0, 0.0, view, view)
    return None
