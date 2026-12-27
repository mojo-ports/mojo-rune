# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/xml/scan.rs
# and crates/rune-svg/src/xml/entity.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pull-style SVG XML tokenizer with bounded, iterative entity expansion."""

from rune_svg.xml_entity import (
    MAX_ENTITY_DEPTH,
    MAX_ENTITY_NAME_LEN,
    MAX_ENTITY_REFS_PER_SITE,
    XmlEntityTable,
    _predefined,
    decode_xml_text,
)


@fieldwise_init
struct XmlSpan(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int

    def read(self, source: String) -> String:
        return String(unsafe_from_utf8=source.as_bytes()[self.start:self.end])


@fieldwise_init
struct RawAttrEntry(Copyable, ImplicitlyCopyable):
    var prefix: XmlSpan
    var local: XmlSpan
    var value_span: XmlSpan
    var decoded: Bool

    def value(self, source: String, decoded_values: String) -> String:
        if self.decoded:
            return self.value_span.read(decoded_values)
        return self.value_span.read(source)


struct RawAttrBuf:
    var entries: List[RawAttrEntry]
    var decoded: String

    def __init__(out self):
        self.entries = List[RawAttrEntry]()
        self.decoded = String()

    def clear(mut self):
        self.entries.clear()
        self.decoded = String()


@fieldwise_init
struct ScanFrame(Copyable, ImplicitlyCopyable):
    var pos: Int
    var end: Int


comptime XML_OPEN_TAG = 0
comptime XML_CLOSE_TAG = 1
comptime XML_TEXT = 2


@fieldwise_init
struct XmlToken(Movable):
    var kind: Int
    var prefix: XmlSpan
    var local: XmlSpan
    var self_closing: Bool
    var text_span: XmlSpan
    var decoded_text: Optional[String]

    def text(self, source: String) -> String:
        if self.decoded_text:
            return self.decoded_text.value().copy()
        return self.text_span.read(source)


def _is_ws(byte: UInt8) -> Bool:
    return byte == 32 or byte == 9 or byte == 10 or byte == 12 or byte == 13


def _is_name_byte(byte: UInt8) -> Bool:
    return (
        48 <= byte <= 57 or 65 <= byte <= 90 or 97 <= byte <= 122
        or byte == 95 or byte == 45 or byte == 46 or byte == 58 or byte >= 128
    )


def _skip_ws[origin: ImmOrigin](bytes: Span[UInt8, origin], var pos: Int) -> Int:
    while pos < len(bytes) and _is_ws(bytes[pos]):
        pos += 1
    return pos


def _name_end[origin: ImmOrigin](bytes: Span[UInt8, origin], var pos: Int) -> Int:
    while pos < len(bytes) and _is_name_byte(bytes[pos]):
        pos += 1
    return pos


def _starts_with[origin: ImmOrigin](
    bytes: Span[UInt8, origin], pos: Int, needle: String
) -> Bool:
    var pattern = needle.as_bytes()
    if len(pattern) > len(bytes) - pos:
        return False
    for i in range(len(pattern)):
        if bytes[pos + i] != pattern[i]:
            return False
    return True


def _past_marker[origin: ImmOrigin](
    bytes: Span[UInt8, origin], start: Int, marker: String, message: String
) raises -> Int:
    for pos in range(start, len(bytes) - marker.byte_length() + 1):
        if _starts_with(bytes, pos, marker):
            return pos + marker.byte_length()
    raise Error(message)


def _find_stop[origin: ImmOrigin](
    bytes: Span[UInt8, origin], start: Int, stop: UInt8
) -> Tuple[Int, Bool]:
    var saw_amp = False
    for pos in range(start, len(bytes)):
        if bytes[pos] == stop:
            return (pos, saw_amp)
        saw_amp = saw_amp or bytes[pos] == 38
    return (len(bytes), saw_amp)


def _split_qname[origin: ImmOrigin](
    bytes: Span[UInt8, origin], start: Int, end: Int
) -> Tuple[XmlSpan, XmlSpan]:
    for pos in range(start, end):
        if bytes[pos] == 58:
            return (XmlSpan(start, pos), XmlSpan(pos + 1, end))
    return (XmlSpan(0, 0), XmlSpan(start, end))


def _skip_decl[origin: ImmOrigin](
    bytes: Span[UInt8, origin], var pos: Int
) -> Int:
    var quote: UInt8 = 0
    while pos < len(bytes):
        var byte = bytes[pos]
        pos += 1
        if quote:
            if byte == quote:
                quote = 0
        elif byte == 34 or byte == 39:
            quote = byte
        elif byte == 62:
            break
    return pos


struct XmlScanner:
    var source: String
    var _frames: List[ScanFrame]
    var _entities: XmlEntityTable
    var _entity_spans: List[XmlSpan]
    var _max_bytes: UInt
    var _expanded_bytes: UInt
    var _entity_refs_at_site: Int

    def __init__(
        out self,
        var source: String,
        max_bytes: UInt,
        var frames: List[ScanFrame] = List[ScanFrame](),
    ):
        frames.clear()
        frames.append(ScanFrame(0, source.byte_length()))
        self.source = source^
        self._frames = frames^
        self._entities = XmlEntityTable()
        self._entity_spans = List[XmlSpan]()
        self._max_bytes = max_bytes
        self._expanded_bytes = 0
        self._entity_refs_at_site = 0

    def into_frames(var self) -> List[ScanFrame]:
        var frames = self._frames^
        self._frames = List[ScanFrame]()
        return frames^

    def _entity_decl(mut self, var pos: Int, end: Int) raises -> Int:
        var bytes = self.source.as_bytes()[:end]
        pos = _skip_ws(bytes, pos)
        if pos + 1 < end and bytes[pos] == 37 and _is_ws(bytes[pos + 1]):
            pos = _skip_ws(bytes, pos + 1)
        var name_start = pos
        var name_end = _name_end(bytes, pos)
        pos = _skip_ws(bytes, name_end)
        if pos < end and (bytes[pos] == 34 or bytes[pos] == 39):
            var value_start = pos + 1
            var value_end = _find_stop(bytes, value_start, bytes[pos])[0]
            if value_end == end:
                raise Error("SVG: unterminated ENTITY value")
            if name_end > name_start:
                var name = XmlSpan(name_start, name_end).read(self.source)
                if name not in self._entities._indices:
                    var span = XmlSpan(value_start, value_end)
                    self._entities.declare(name^, span.read(self.source))
                    self._entity_spans.append(span)
            pos = value_end + 1
        return _skip_decl(bytes, pos)

    def _doctype(mut self, var pos: Int, end: Int) raises -> Int:
        var quote: UInt8 = 0
        var in_subset = False
        while pos < end:
            var bytes = self.source.as_bytes()[:end]
            var byte = bytes[pos]
            if quote:
                if byte == quote:
                    quote = 0
            elif byte == 34 or byte == 39:
                quote = byte
            elif not in_subset:
                if byte == 91:
                    in_subset = True
                elif byte == 62:
                    return pos + 1
            elif byte == 93:
                in_subset = False
            elif _starts_with(bytes, pos, "<!--"):
                pos = _past_marker(bytes, pos + 4, "-->", "SVG: unterminated XML comment in DOCTYPE")
                continue
            elif _starts_with(bytes, pos, "<!ENTITY") and pos + 8 < end and _is_ws(bytes[pos + 8]):
                pos = self._entity_decl(pos + 8, end)
                continue
            elif _starts_with(bytes, pos, "<!"):
                pos = _skip_decl(bytes, pos + 2)
                continue
            pos += 1
        raise Error("SVG: unterminated DOCTYPE declaration")

    def _decode(mut self, span: XmlSpan) raises -> String:
        return decode_xml_text(
            span.read(self.source), self._entities, self._max_bytes, self._expanded_bytes
        )

    def _text(mut self, span: XmlSpan, saw_amp: Bool) raises -> XmlToken:
        var decoded = Optional[String]()
        if saw_amp:
            decoded = Optional(self._decode(span))
        return XmlToken(XML_TEXT, XmlSpan(0, 0), XmlSpan(0, 0), False, span, decoded^)

    def _close_tag(mut self, start: Int, end: Int) raises -> XmlToken:
        var bytes = self.source.as_bytes()[:end]
        var name_start = _skip_ws(bytes, start)
        var name_end = _name_end(bytes, name_start)
        var pos = _skip_ws(bytes, name_end)
        if name_end == name_start or pos == end or bytes[pos] != 62:
            raise Error("SVG: malformed closing tag")
        var prefix, local = _split_qname(bytes, name_start, name_end)
        self._frames.append(ScanFrame(pos + 1, end))
        return XmlToken(XML_CLOSE_TAG, prefix, local, False, XmlSpan(0, 0), Optional[String]())

    def _open_tag(mut self, start: Int, end: Int, mut attrs: RawAttrBuf) raises -> XmlToken:
        attrs.clear()
        var bytes = self.source.as_bytes()[:end]
        var pos = _name_end(bytes, start)
        if pos == start:
            raise Error("SVG: malformed opening tag")
        var prefix, local = _split_qname(bytes, start, pos)
        while True:
            var bytes = self.source.as_bytes()[:end]
            pos = _skip_ws(bytes, pos)
            if pos == end:
                raise Error("SVG: unterminated opening tag")
            var self_closing = _starts_with(bytes, pos, "/>")
            if bytes[pos] == 62 or self_closing:
                self._frames.append(ScanFrame(pos + 1 + Int(self_closing), end))
                return XmlToken(XML_OPEN_TAG, prefix, local, self_closing, XmlSpan(0, 0), Optional[String]())
            var attr_start = pos
            pos = _name_end(bytes, pos)
            if pos == attr_start:
                raise Error("SVG: malformed attribute name")
            var attr_prefix, attr_local = _split_qname(bytes, attr_start, pos)
            pos = _skip_ws(bytes, pos)
            if pos == end or bytes[pos] != 61:
                raise Error("SVG: expected '=' after attribute name")
            pos = _skip_ws(bytes, pos + 1)
            if pos == end or (bytes[pos] != 34 and bytes[pos] != 39):
                raise Error("SVG: expected quoted attribute value")
            var value_start = pos + 1
            var value_end, saw_amp = _find_stop(bytes, value_start, bytes[pos])
            if value_end == end:
                raise Error("SVG: unterminated attribute value")
            var value = XmlSpan(value_start, value_end)
            if saw_amp:
                var decoded_start = attrs.decoded.byte_length()
                attrs.decoded += self._decode(value)
                value = XmlSpan(decoded_start, attrs.decoded.byte_length())
            attrs.entries.append(RawAttrEntry(attr_prefix, attr_local, value, saw_amp))
            pos = value_end + 1

    def _expand_markup_ref(mut self, start: Int, end: Int) raises -> Bool:
        """Push expansion frames if the reference names a declared entity."""
        var bytes = self.source.as_bytes()[:end]
        var name_start = start + 1
        if name_start == end:
            raise Error("SVG: unterminated XML entity reference")
        var pos = name_start
        while pos < end and _is_name_byte(bytes[pos]):
            pos += 1
            if pos - name_start > MAX_ENTITY_NAME_LEN:
                raise Error("SVG: XML entity name exceeds maximum length")
        if pos == end or pos == name_start or bytes[pos] != 59:
            return False
        var name = XmlSpan(name_start, pos).read(self.source)
        if _predefined(name):
            return False
        var index = self._entities._indices.get(name)
        if not index:
            return False
        if len(self._frames) >= MAX_ENTITY_DEPTH or self._entity_refs_at_site >= MAX_ENTITY_REFS_PER_SITE:
            raise Error("SVG exceeds maximum entity expansion depth")
        var span = self._entity_spans[index.value()]
        self._expanded_bytes += min(UInt(span.end - span.start), UInt.max - self._expanded_bytes)
        if self._expanded_bytes > self._max_bytes:
            raise Error("SVG exceeds maximum expanded byte budget")
        self._entity_refs_at_site += 1
        self._frames.append(ScanFrame(pos + 1, end))
        self._frames.append(ScanFrame(span.start, span.end))
        return True

    def next_token_pooled(mut self, mut attrs: RawAttrBuf) raises -> Optional[XmlToken]:
        """At each opening tag, replace the caller's attribute scratch buffer."""
        while self._frames:
            var frame = self._frames.pop()
            var start = frame.pos
            var end = frame.end
            var bytes = self.source.as_bytes()[:end]
            if not self._frames:
                self._entity_refs_at_site = 0
            if start >= end:
                continue
            if bytes[start] == 60:
                if _starts_with(bytes, start, "<!--"):
                    var next_pos = _past_marker(bytes, start + 4, "-->", "SVG: unterminated XML comment")
                    self._frames.append(ScanFrame(next_pos, end))
                elif _starts_with(bytes, start, "<![CDATA["):
                    var next_pos = _past_marker(bytes, start + 9, "]]>", "SVG: unterminated CDATA section")
                    self._frames.append(ScanFrame(next_pos, end))
                    return Optional(self._text(XmlSpan(start + 9, next_pos - 3), False))
                elif _starts_with(bytes, start, "<?"):
                    var next_pos = _past_marker(bytes, start + 2, "?>", "SVG: unterminated processing instruction")
                    self._frames.append(ScanFrame(next_pos, end))
                elif _starts_with(bytes, start, "<!DOCTYPE") and not self._frames:
                    var next_pos = self._doctype(start + 9, end)
                    self._frames.append(ScanFrame(next_pos, end))
                elif _starts_with(bytes, start, "<!"):
                    var next_pos = _past_marker(bytes, start + 2, ">", "SVG: unterminated XML declaration")
                    self._frames.append(ScanFrame(next_pos, end))
                elif _starts_with(bytes, start, "</"):
                    return Optional(self._close_tag(start + 2, end))
                else:
                    return Optional(self._open_tag(start + 1, end, attrs))
                continue

            if not self._entity_spans:
                var stop, saw_amp = _find_stop(bytes, start, 60)
                self._frames.append(ScanFrame(stop, end))
                return Optional(self._text(XmlSpan(start, stop), saw_amp))
            var saw_amp = False
            var stop = start
            var expanded = False
            while stop < end:
                var byte = self.source.as_bytes()[stop]
                if byte == 60:
                    break
                if byte == 38:
                    if self._expand_markup_ref(stop, end):
                        expanded = True
                        break
                    saw_amp = True
                stop += 1
            if not expanded:
                self._frames.append(ScanFrame(stop, end))
            if stop > start:
                return Optional(self._text(XmlSpan(start, stop), saw_amp))
        return Optional[XmlToken]()
