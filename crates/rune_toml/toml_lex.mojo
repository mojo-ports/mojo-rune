# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/lex.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Context-driven TOML v1.0 lexer for whitespace, comments, keys, and strings.

The SWAR word scanners (find_*_stop) are plain byte loops here with identical results.
Cow<str> results are plain Strings. peek() returns -1 at end of input."""

from rune_toml.toml_error import TSpan, TomlError, TomlErrorKind
from rune_toml.toml_scalar import looks_like_date, parse_unquoted_scalar
from rune_toml.toml_value import Value


def is_bare_key_byte(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b == 45


def is_ws(b: Int) -> Bool:
    return b == 32 or b == 9


def is_disallowed_ctrl(b: Int) -> Bool:
    return (b >= 0 and b <= 8) or b == 0x0B or b == 0x0C or (b >= 0x0E and b <= 0x1F) or b == 0x7F


def is_value_delim(b: Int) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 35 or b == 44 or b == 93 or b == 125


def not_printable(b: UInt8) -> Bool:
    return b < 0x20 or b > 0x7E


def find_comment_stop(bytes: Span[mut=False, UInt8, _], start: Int) -> Int:
    """First index >= start whose byte is outside printable ASCII 0x20..=0x7e (len if none)."""
    var i = start
    while i < len(bytes):
        if not_printable(bytes[i]):
            return i
        i += 1
    return len(bytes)


def find_basic_string_stop(bytes: Span[mut=False, UInt8, _], start: Int) -> Int:
    var i = start
    while i < len(bytes):
        var b = bytes[i]
        if not_printable(b) or b == 34 or b == 92:
            return i
        i += 1
    return len(bytes)


def find_literal_string_stop(bytes: Span[mut=False, UInt8, _], start: Int) -> Int:
    var i = start
    while i < len(bytes):
        var b = bytes[i]
        if not_printable(b) or b == 39:
            return i
        i += 1
    return len(bytes)


def find_non_bare_key(bytes: Span[mut=False, UInt8, _], start: Int) -> Int:
    var i = start
    while i < len(bytes):
        if not is_bare_key_byte(bytes[i]):
            return i
        i += 1
    return len(bytes)


def push_char(mut out: List[UInt8], code: Int):
    """UTF-8 encodes a Unicode scalar value."""
    if code < 0x80:
        out.append(UInt8(code))
    elif code < 0x800:
        out.append(UInt8(0xC0 | (code >> 6)))
        out.append(UInt8(0x80 | (code & 0x3F)))
    elif code < 0x10000:
        out.append(UInt8(0xE0 | (code >> 12)))
        out.append(UInt8(0x80 | ((code >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (code & 0x3F)))
    else:
        out.append(UInt8(0xF0 | (code >> 18)))
        out.append(UInt8(0x80 | ((code >> 12) & 0x3F)))
        out.append(UInt8(0x80 | ((code >> 6) & 0x3F)))
        out.append(UInt8(0x80 | (code & 0x3F)))


struct Lexer(Copyable):
    var input: String
    var bytes: List[UInt8]
    var pos: Int

    def __init__(out self, input: String):
        self.input = input
        self.bytes = List[UInt8](input.as_bytes())
        self.pos = 0

    def is_eof(self) -> Bool:
        return self.pos >= len(self.bytes)

    def peek(self) -> Int:
        if self.pos < len(self.bytes):
            return Int(self.bytes[self.pos])
        return -1

    def peek_at(self, delta: Int) -> Int:
        if self.pos + delta < len(self.bytes):
            return Int(self.bytes[self.pos + delta])
        return -1

    def advance(mut self, n: Int):
        self.pos += n

    def bump(mut self) -> Int:
        var b = self.peek()
        if b >= 0:
            self.pos += 1
        return b

    def starts_with(self, prefix: String) -> Bool:
        var p = prefix.as_bytes()
        if self.pos + len(p) > len(self.bytes):
            return False
        for i in range(len(p)):
            if self.bytes[self.pos + i] != p[i]:
                return False
        return True

    def text(self, start: Int, end: Int) -> String:
        return String(unsafe_from_utf8=Span(self.bytes)[start:end])

    def err(self, kind: TomlErrorKind, offset: Int) -> TomlError:
        return TomlError.at(kind, self.input, offset)

    def skip_ws(mut self):
        while is_ws(self.peek()):
            self.pos += 1

    def consume_newline(mut self) raises TomlError -> Bool:
        var b = self.peek()
        if b == 10:
            self.pos += 1
            return True
        if b == 13:
            if self.peek_at(1) == 10:
                self.pos += 2
                return True
            raise self.err(TomlErrorKind.BareCarriageReturn, self.pos)
        return False

    def skip_comment(mut self) raises TomlError:
        self.pos += 1
        while True:
            self.pos = find_comment_stop(self.bytes, self.pos)
            var b = self.peek()
            if b < 0:
                return
            if b == 10:
                return
            if b == 13:
                if self.peek_at(1) == 10:
                    return
                raise self.err(TomlErrorKind.BareCarriageReturn, self.pos)
            if is_disallowed_ctrl(b):
                raise self.err(TomlErrorKind.InvalidControlChar, self.pos)
            self.pos += 1

    def skip_ws_comment_newlines(mut self) raises TomlError:
        while True:
            self.skip_ws()
            if self.peek() == 35:
                self.skip_comment()
            if not self.consume_newline():
                return

    def expect_eol_or_eof(mut self) raises TomlError:
        self.skip_ws()
        if self.peek() == 35:
            self.skip_comment()
        if self.is_eof() or self.consume_newline():
            return
        raise self.err(TomlErrorKind.ExpectedNewline, self.pos)

    def scan_simple_key(mut self) raises TomlError -> String:
        var start = self.pos
        var b = self.peek()
        if b == 34:
            if self.starts_with("\"\"\""):
                raise self.err(TomlErrorKind.MultilineKey, start)
            return self.scan_basic_string()
        if b == 39:
            if self.starts_with("'''"):
                raise self.err(TomlErrorKind.MultilineKey, start)
            return self.scan_literal_string()
        if b >= 0 and is_bare_key_byte(UInt8(b)):
            self.pos += 1
            self.pos = find_non_bare_key(self.bytes, self.pos)
            return self.text(start, self.pos)
        raise self.err(TomlErrorKind.ExpectedKey, start)

    def scan_key_into(mut self, mut out: List[String]) raises TomlError:
        """Scans a simple or dotted key into `out`, clearing prior entries."""
        out.clear()
        out.append(self.scan_simple_key())
        while True:
            var saved = self.pos
            self.skip_ws()
            if self.peek() == 46:
                self.pos += 1
                self.skip_ws()
                out.append(self.scan_simple_key())
            else:
                self.pos = saved
                break

    def append_text(self, mut out: List[UInt8], start: Int, end: Int):
        for i in range(start, end):
            out.append(self.bytes[i])

    def scan_basic_string(mut self) raises TomlError -> String:
        var start = self.pos
        self.pos += 1
        var out = List[UInt8]()
        var chunk_start = self.pos
        while True:
            self.pos = find_basic_string_stop(self.bytes, self.pos)
            var b = self.peek()
            if b < 0:
                raise self.err(TomlErrorKind.UnterminatedString, start)
            if b == 34:
                self.append_text(out, chunk_start, self.pos)
                self.pos += 1
                return String(unsafe_from_utf8=out)
            if b == 92:
                self.append_text(out, chunk_start, self.pos)
                self.pos += 1
                self.scan_escape(out)
                chunk_start = self.pos
            elif b == 10:
                raise self.err(TomlErrorKind.UnterminatedString, self.pos)
            elif b == 13:
                var kind = TomlErrorKind.UnterminatedString if self.peek_at(1) == 10 else TomlErrorKind.BareCarriageReturn
                raise self.err(kind, self.pos)
            elif is_disallowed_ctrl(b):
                raise self.err(TomlErrorKind.InvalidControlChar, self.pos)
            else:
                self.pos += 1

    def scan_multiline_basic_string(mut self) raises TomlError -> String:
        var start = self.pos
        self.pos += 3
        _ = self.consume_newline()
        var out = List[UInt8]()
        var chunk_start = self.pos
        while True:
            var b = self.peek()
            if b < 0:
                raise self.err(TomlErrorKind.UnterminatedString, start)
            if b == 34:
                if self.try_close_multiline(34, chunk_start, out):
                    return String(unsafe_from_utf8=out)
            elif b == 92:
                self.append_text(out, chunk_start, self.pos)
                var esc_pos = self.pos
                self.pos += 1
                var n = self.peek()
                if n == 32 or n == 9 or n == 10 or n == 13:
                    self.skip_ws()
                    if not self.consume_newline():
                        raise self.err(TomlErrorKind.InvalidEscape, esc_pos)
                    while True:
                        self.skip_ws()
                        if not self.consume_newline():
                            break
                else:
                    self.scan_escape(out)
                chunk_start = self.pos
            elif b == 13:
                if self.peek_at(1) == 10:
                    self.pos += 2
                else:
                    raise self.err(TomlErrorKind.BareCarriageReturn, self.pos)
            elif is_disallowed_ctrl(b):
                raise self.err(TomlErrorKind.InvalidControlChar, self.pos)
            else:
                self.pos += 1

    def scan_literal_string(mut self) raises TomlError -> String:
        var start = self.pos
        self.pos += 1
        var body_start = self.pos
        while True:
            self.pos = find_literal_string_stop(self.bytes, self.pos)
            var b = self.peek()
            if b < 0:
                raise self.err(TomlErrorKind.UnterminatedString, start)
            if b == 39:
                var t = self.text(body_start, self.pos)
                self.pos += 1
                return t^
            elif b == 10:
                raise self.err(TomlErrorKind.UnterminatedString, self.pos)
            elif b == 13:
                var kind = TomlErrorKind.UnterminatedString if self.peek_at(1) == 10 else TomlErrorKind.BareCarriageReturn
                raise self.err(kind, self.pos)
            elif is_disallowed_ctrl(b):
                raise self.err(TomlErrorKind.InvalidControlChar, self.pos)
            else:
                self.pos += 1

    def scan_multiline_literal_string(mut self) raises TomlError -> String:
        var start = self.pos
        self.pos += 3
        _ = self.consume_newline()
        var out = List[UInt8]()
        var chunk_start = self.pos
        while True:
            var b = self.peek()
            if b < 0:
                raise self.err(TomlErrorKind.UnterminatedString, start)
            if b == 39:
                if self.try_close_multiline(39, chunk_start, out):
                    return String(unsafe_from_utf8=out)
            elif b == 13:
                if self.peek_at(1) == 10:
                    self.pos += 2
                else:
                    raise self.err(TomlErrorKind.BareCarriageReturn, self.pos)
            elif is_disallowed_ctrl(b):
                raise self.err(TomlErrorKind.InvalidControlChar, self.pos)
            else:
                self.pos += 1

    def try_close_multiline(mut self, quote: Int, chunk_start: Int, mut out: List[UInt8]) raises TomlError -> Bool:
        """Returns True (with the finished text in `out`) when a closing delimiter was consumed."""
        var q_start = self.pos
        var run = 0
        while self.peek_at(run) == quote:
            run += 1
        if run < 3:
            self.pos += run
            return False
        if run > 5:
            raise self.err(TomlErrorKind.InvalidMultilineQuote, q_start + 5)
        self.append_text(out, chunk_start, q_start)
        for _ in range(run - 3):
            out.append(UInt8(quote))
        self.pos = q_start + run
        return True

    def scan_escape(mut self, mut out: List[UInt8]) raises TomlError:
        var esc_pos = max(self.pos - 1, 0)
        var b = self.bump()
        if b == 98:
            out.append(8)
        elif b == 116:
            out.append(9)
        elif b == 110:
            out.append(10)
        elif b == 102:
            out.append(12)
        elif b == 114:
            out.append(13)
        elif b == 34:
            out.append(34)
        elif b == 92:
            out.append(92)
        elif b == 117:
            push_char(out, self.scan_unicode_escape(4, esc_pos))
        elif b == 85:
            push_char(out, self.scan_unicode_escape(8, esc_pos))
        else:
            raise self.err(TomlErrorKind.InvalidEscape, esc_pos)

    def scan_unicode_escape(mut self, digits: Int, esc_pos: Int) raises TomlError -> Int:
        var code = 0
        for _ in range(digits):
            var b = self.bump()
            if b < 0:
                raise self.err(TomlErrorKind.InvalidUnicodeEscape, esc_pos)
            var nibble: Int
            if b >= 48 and b <= 57:
                nibble = b - 48
            elif b >= 97 and b <= 102:
                nibble = b - 97 + 10
            elif b >= 65 and b <= 70:
                nibble = b - 65 + 10
            else:
                raise self.err(TomlErrorKind.InvalidUnicodeEscape, esc_pos)
            code = (code << 4) | nibble
        if code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF):
            raise self.err(TomlErrorKind.InvalidUnicodeEscape, esc_pos)
        return code

    def scan_scalar_value(mut self) raises TomlError -> Tuple[Value, TSpan]:
        var start = self.pos
        var b = self.peek()
        if b < 0:
            raise self.err(TomlErrorKind.ExpectedValue, start)
        if b == 34:
            var s: String
            if self.starts_with("\"\"\""):
                s = self.scan_multiline_basic_string()
            else:
                s = self.scan_basic_string()
            return (Value.string(s^), TSpan(start, self.pos))
        if b == 39:
            var s: String
            if self.starts_with("'''"):
                s = self.scan_multiline_literal_string()
            else:
                s = self.scan_literal_string()
            return (Value.string(s^), TSpan(start, self.pos))
        while self.peek() >= 0 and not is_value_delim(self.peek()):
            self.pos += 1
        if (
            self.pos - start == 10
            and looks_like_date(Span(self.bytes)[start : self.pos])
            and self.peek() == 32
            and self.peek_at(1) >= 48
            and self.peek_at(1) <= 57
        ):
            self.pos += 1
            while self.peek() >= 0 and not is_value_delim(self.peek()):
                self.pos += 1
        var raw = self.text(start, self.pos)
        if raw.byte_length() == 0:
            raise self.err(TomlErrorKind.ExpectedValue, start)
        var value = parse_unquoted_scalar(raw, self.input, start)
        return (value^, TSpan(start, self.pos))
