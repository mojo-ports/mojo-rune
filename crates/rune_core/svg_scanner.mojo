# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/svg_sanitize/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Internal iterative tokenizer for the restricted SVG sanitizer."""
from rune_core.svg_entities import validate_svg_entities
from rune_core.svg_prolog import validate_xml_declaration
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind
from rune_core.svg_tag_name import scan_svg_tag_name


def _decode_svg_entities(raw: String) -> String:
    var bytes = raw.as_bytes()
    var out = String()
    var at = 0
    while at < len(bytes):
        if bytes[at] != 38:
            var start = at
            while at < len(bytes) and bytes[at] != 38:
                at += 1
            out += String(unsafe_from_utf8=bytes[start:at])
            continue
        var semi = at + 1
        while semi < len(bytes) and bytes[semi] != 59:
            semi += 1
        var entity = String(unsafe_from_utf8=bytes[at + 1:semi])
        if entity == "amp":
            out += "&"
        elif entity == "lt":
            out += "<"
        elif entity == "gt":
            out += ">"
        elif entity == "quot":
            out += "\""
        else:
            out += "'"
        at = semi + 1
    return out^


def _xml_text_is_whitespace(raw: String) -> Bool:
    for byte in raw.as_bytes():
        if byte != 0x20 and byte != 0x09 and byte != 0x0A and byte != 0x0C and byte != 0x0D:
            return False
    return True


def _xml_comment_is_invalid(body: String) -> Bool:
    var bytes = body.as_bytes()
    if len(bytes) > 0 and bytes[len(bytes) - 1] == 45:
        return True
    for i in range(len(bytes) - 1):
        if bytes[i] == 45 and bytes[i + 1] == 45:
            return True
    return False


def _contains_byte(raw: String, needle: UInt8) -> Bool:
    for byte in raw.as_bytes():
        if byte == needle:
            return True
    return False


def _trim_xml_ws(raw: String) -> String:
    var bytes = raw.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and (
        bytes[start] == 0x20 or bytes[start] == 0x09 or bytes[start] == 0x0A
        or bytes[start] == 0x0C or bytes[start] == 0x0D
    ):
        start += 1
    while end > start and (
        bytes[end - 1] == 0x20 or bytes[end - 1] == 0x09 or bytes[end - 1] == 0x0A
        or bytes[end - 1] == 0x0C or bytes[end - 1] == 0x0D
    ):
        end -= 1
    return String(unsafe_from_utf8=bytes[start:end])


enum SvgTokenKind(Copyable, ImplicitlyCopyable, Equatable):
    case End
    case Open
    case Close
    case Text


@fieldwise_init
struct SvgAttribute(Copyable, ImplicitlyCopyable, Equatable):
    var name: String
    var value: String


@fieldwise_init
struct SvgToken:
    var kind: SvgTokenKind
    var name: String
    var text: String
    var self_closing: Bool
    var attrs: List[SvgAttribute]

    def reset(mut self):
        self.kind = SvgTokenKind.End
        self.name = ""
        self.text = ""
        self.self_closing = False
        self.attrs.clear()


@fieldwise_init
struct SvgScanner:
    var source: String
    var pos: Int
    var max_attrs: UInt
    var seen_xml_decl: Bool
    var seen_comment: Bool
    var seen_markup: Bool
    var seen_non_ws_text: Bool

    @staticmethod
    def new(raw: String, max_attrs: UInt) -> SvgScanner:
        var bytes = raw.as_bytes()
        var source = String(unsafe_from_utf8=bytes[3:]) if len(bytes) >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF else raw.copy()
        return SvgScanner(source^, 0, max_attrs, False, False, False, False)

    def _malformed(self, message: String) -> Optional[SvgDiagnostic]:
        return Optional[SvgDiagnostic](SvgDiagnostic.new(SvgDiagnosticKind.MalformedXml, message))

    def _prolog(self, message: String) -> Optional[SvgDiagnostic]:
        return Optional[SvgDiagnostic](SvgDiagnostic.new(SvgDiagnosticKind.DisallowedProlog, message))

    def _attr_fault(self, tag: String, attr: String, detail: String) -> Optional[SvgDiagnostic]:
        var message = String(detail)
        return Optional[SvgDiagnostic](
            SvgDiagnostic.on_attribute(SvgDiagnosticKind.MalformedXml, tag, attr, message)
        )

    def next_token(mut self, mut token: SvgToken) -> Optional[SvgDiagnostic]:
        token.reset()
        while self.pos < self.source.byte_length():
            var bytes = self.source.as_bytes()
            var rem = String(unsafe_from_utf8=bytes[self.pos:])
            if bytes[self.pos] != 60:
                var end = self.pos
                while end < len(bytes) and bytes[end] != 60:
                    end += 1
                token.kind = SvgTokenKind.Text
                token.text = String(unsafe_from_utf8=bytes[self.pos:end])
                if not _xml_text_is_whitespace(token.text):
                    self.seen_non_ws_text = True
                self.pos = end
                return None
            if rem.startswith("<!--"):
                var body_start = self.pos + 4
                var end = body_start
                while end + 2 < len(bytes) and not (
                    bytes[end] == 45 and bytes[end + 1] == 45 and bytes[end + 2] == 62
                ):
                    end += 1
                if end + 2 >= len(bytes):
                    return self._malformed("unterminated XML comment")
                var body = String(unsafe_from_utf8=bytes[body_start:end])
                if _xml_comment_is_invalid(body):
                    return self._malformed("XML comment contains disallowed '--'")
                self.seen_comment = True
                self.pos = end + 3
                continue
            if rem.startswith("<!"):
                return self._prolog("XML DTD, entity declaration, or CDATA is not allowed")
            if rem.startswith("<?"):
                var end = self.pos + 2
                while end + 1 < len(bytes) and not (bytes[end] == 63 and bytes[end + 1] == 62):
                    end += 1
                if end + 1 >= len(bytes):
                    return self._malformed("unterminated processing instruction")
                if self.seen_xml_decl or self.seen_comment or self.seen_markup or self.seen_non_ws_text:
                    return self._prolog("XML processing instruction is not allowed")
                var pi = String(unsafe_from_utf8=bytes[self.pos + 2:end])
                var error = validate_xml_declaration(pi)
                if error:
                    return error^
                self.seen_xml_decl = True
                self.pos = end + 2
                continue
            if rem.startswith("</"):
                var close = self.pos + 2
                while close < len(bytes) and bytes[close] != 62:
                    close += 1
                if close >= len(bytes):
                    return self._malformed("unterminated closing tag")
                var inner = String(unsafe_from_utf8=bytes[self.pos + 2:close])
                if _contains_byte(inner, 60):
                    return self._malformed("unexpected '<' in closing tag")
                var name = _trim_xml_ws(inner)
                var scan = scan_svg_tag_name(name, 0)
                if not scan.valid or scan.end != len(name.as_bytes()):
                    var message = String("invalid closing tag name \"")
                    message += name
                    message += "\""
                    return self._malformed(message)
                token.kind = SvgTokenKind.Close
                token.name = name
                self.seen_markup = True
                self.pos = close + 1
                return None
            self.seen_markup = True
            var open_err = self._scan_open_tag(token)
            if open_err:
                return open_err^
            return None
        return None

    def _scan_open_tag(mut self, mut token: SvgToken) -> Optional[SvgDiagnostic]:
        var bytes = self.source.as_bytes()
        var base = self.pos
        var scan = scan_svg_tag_name(self.source, base + 1)
        var name = String(unsafe_from_utf8=bytes[base + 1:scan.end])
        if not scan.valid:
            var message = String("invalid opening tag name \"")
            message += name
            message += "\""
            return self._malformed(message)
        token.name = name
        var at = scan.end
        while True:
            var ws_start = at
            while at < len(bytes) and (
                bytes[at] == 0x20 or bytes[at] == 0x09 or bytes[at] == 0x0A
                or bytes[at] == 0x0C or bytes[at] == 0x0D
            ):
                at += 1
            var saw_ws = at > ws_start
            if at >= len(bytes):
                var message = String("unterminated opening tag <")
                message += name
                message += ">"
                return self._malformed(message)
            if bytes[at] == 62:
                token.kind = SvgTokenKind.Open
                token.self_closing = False
                self.pos = at + 1
                return None
            if bytes[at] == 47:
                if at + 1 >= len(bytes) or bytes[at + 1] != 62:
                    var message = String("malformed self-closing tag <")
                    message += name
                    message += "/>"
                    return self._malformed(message)
                token.kind = SvgTokenKind.Open
                token.self_closing = True
                self.pos = at + 2
                return None
            if not saw_ws:
                var message = String("missing whitespace before attribute on <")
                message += name
                message += ">"
                return Optional[SvgDiagnostic](
                    SvgDiagnostic.on_element(SvgDiagnosticKind.MalformedXml, name, message)
                )
            var attr_start = at
            var attr_scan = scan_svg_tag_name(self.source, at)
            at = attr_scan.end
            var attr_name = String(unsafe_from_utf8=bytes[attr_start:at])
            if not attr_scan.valid:
                var message = String("invalid attribute name \"")
                message += attr_name
                message += "\" on <"
                message += name
                message += ">"
                return Optional[SvgDiagnostic](
                    SvgDiagnostic.on_element(SvgDiagnosticKind.MalformedXml, name, message)
                )
            while at < len(bytes) and (
                bytes[at] == 0x20 or bytes[at] == 0x09 or bytes[at] == 0x0A
                or bytes[at] == 0x0C or bytes[at] == 0x0D
            ):
                at += 1
            if at >= len(bytes) or bytes[at] != 61:
                var message = String("expected '=' after attribute \"")
                message += attr_name
                message += "\" on <"
                message += name
                message += ">"
                return self._attr_fault(name, attr_name, message)
            at += 1
            while at < len(bytes) and (
                bytes[at] == 0x20 or bytes[at] == 0x09 or bytes[at] == 0x0A
                or bytes[at] == 0x0C or bytes[at] == 0x0D
            ):
                at += 1
            if at >= len(bytes) or (bytes[at] != 34 and bytes[at] != 39):
                var message = String("attribute \"")
                message += attr_name
                message += "\" on <"
                message += name
                message += "> must be quoted"
                return self._attr_fault(name, attr_name, message)
            var quote = bytes[at]
            var value_start = at + 1
            at = value_start
            while at < len(bytes) and bytes[at] != quote and bytes[at] != 60 and bytes[at] != 38:
                at += 1
            if at >= len(bytes):
                var message = String("unterminated attribute \"")
                message += attr_name
                message += "\" on <"
                message += name
                message += ">"
                return self._attr_fault(name, attr_name, message)
            if bytes[at] == 60:
                var message = String("unescaped '<' in attribute \"")
                message += attr_name
                message += "\" on <"
                message += name
                message += ">"
                return self._attr_fault(name, attr_name, message)
            if bytes[at] == 38:
                while at < len(bytes) and bytes[at] != quote and bytes[at] != 60:
                    at += 1
                if at >= len(bytes):
                    var message = String("unterminated attribute \"")
                    message += attr_name
                    message += "\" on <"
                    message += name
                    message += ">"
                    return self._attr_fault(name, attr_name, message)
                if bytes[at] == 60:
                    var message = String("unescaped '<' in attribute \"")
                    message += attr_name
                    message += "\" on <"
                    message += name
                    message += ">"
                    return self._attr_fault(name, attr_name, message)
            var value_end = at
            var raw_value = String(unsafe_from_utf8=bytes[value_start:value_end])
            at += 1
            if len(token.attrs) >= Int(self.max_attrs):
                var message = String("too many attributes on <")
                message += name
                message += "> (limit "
                message += String(self.max_attrs)
                message += ")"
                return Optional[SvgDiagnostic](
                    SvgDiagnostic.on_element(SvgDiagnosticKind.LimitExceeded, name, message)
                )
            for existing in token.attrs:
                if existing.name == attr_name:
                    var message = String("duplicate attribute \"")
                    message += attr_name
                    message += "\" on <"
                    message += name
                    message += ">"
                    return self._attr_fault(name, attr_name, message)
            var entity_error = validate_svg_entities(raw_value)
            if entity_error:
                var error_message = entity_error.value()
                var kind = (
                    SvgDiagnosticKind.MalformedXml
                    if error_message == "malformed XML entity"
                    else SvgDiagnosticKind.DisallowedEntity
                )
                return Optional[SvgDiagnostic](SvgDiagnostic.new(kind, error_message))
            var decoded = _decode_svg_entities(raw_value)
            token.attrs.append(SvgAttribute(attr_name, decoded^))
