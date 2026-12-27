# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed error reporting and source spans for TOML parsing, writing, and editing."""


@fieldwise_init
struct TSpan(Copyable, Equatable, Defaultable, Writable):
    """Half-open UTF-8 byte range [start, end) within a TOML source string."""

    var start: Int
    var end: Int

    def __init__(out self):
        self.start = 0
        self.end = 0

    def len(self) -> Int:
        return max(self.end - self.start, 0)

    def is_empty(self) -> Bool:
        return self.start >= self.end

    def __eq__(self, other: Self) -> Bool:
        return self.start == other.start and self.end == other.end


enum TomlErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case UnexpectedEof
    case ExpectedKey
    case ExpectedEquals
    case ExpectedValue
    case ExpectedNewline
    case ExpectedCommaOrEnd
    case ExpectedTableClose
    case UnterminatedString
    case InvalidControlChar
    case BareCarriageReturn
    case InvalidEscape
    case InvalidUnicodeEscape
    case InvalidMultilineQuote
    case MultilineKey
    case InvalidNumber
    case NumberOutOfRange
    case InvalidDatetime
    case InvalidLiteral
    case DuplicateKey
    case DuplicateTable
    case RedefinedTable
    case ImmutableInlineTable
    case MaxDepthExceeded
    case TrailingCommaInInlineTable
    case NewlineInInlineTable
    case InvalidRootValue
    case InvalidPath
    case NotATable
    case UnsupportedEdit

    def message(self) -> String:
        match self:
            case Self.UnexpectedEof:
                return "unexpected end of input"
            case Self.ExpectedKey:
                return "expected a TOML key"
            case Self.ExpectedEquals:
                return "expected '=' after key"
            case Self.ExpectedValue:
                return "expected a TOML value"
            case Self.ExpectedNewline:
                return "expected newline or end of input"
            case Self.ExpectedCommaOrEnd:
                return "expected ',' or closing delimiter"
            case Self.ExpectedTableClose:
                return "expected closing ']' in table header"
            case Self.UnterminatedString:
                return "unterminated string literal"
            case Self.InvalidControlChar:
                return "disallowed control character"
            case Self.BareCarriageReturn:
                return "bare carriage return ('\\r') without '\\n'"
            case Self.InvalidEscape:
                return "invalid escape sequence in string"
            case Self.InvalidUnicodeEscape:
                return "invalid Unicode escape sequence"
            case Self.InvalidMultilineQuote:
                return "too many consecutive quotes in multiline string"
            case Self.MultilineKey:
                return "multiline strings cannot be used as keys"
            case Self.InvalidNumber:
                return "invalid TOML number"
            case Self.NumberOutOfRange:
                return "integer out of signed 64-bit range"
            case Self.InvalidDatetime:
                return "invalid RFC 3339 date or time"
            case Self.InvalidLiteral:
                return "invalid unquoted literal"
            case Self.DuplicateKey:
                return "duplicate key in table"
            case Self.DuplicateTable:
                return "duplicate table definition"
            case Self.RedefinedTable:
                return "table header conflicts with existing value"
            case Self.ImmutableInlineTable:
                return "cannot extend or reopen an inline table"
            case Self.MaxDepthExceeded:
                return "maximum nesting depth exceeded"
            case Self.TrailingCommaInInlineTable:
                return "trailing comma is not allowed in inline table"
            case Self.NewlineInInlineTable:
                return "newlines and comments are not allowed in inline table"
            case Self.InvalidRootValue:
                return "TOML document root must be a table"
            case Self.InvalidPath:
                return "key path must not be empty"
            case Self.NotATable:
                return "intermediate path segment is not a table"
            case Self.UnsupportedEdit:
                return "cannot surgically edit inside an array of tables"


struct TomlError(Copyable, Equatable, Writable):
    """Offset is a zero-based byte offset; line and col are one-based (col in scalar values).
    Non-parse errors have offset 0, line 1, col 1."""

    var kind: TomlErrorKind
    var offset: Int
    var line: Int
    var col: Int

    def __init__(out self, kind: TomlErrorKind, offset: Int, line: Int, col: Int):
        self.kind = kind
        self.offset = offset
        self.line = line
        self.col = col

    @staticmethod
    def at(kind: TomlErrorKind, input: String, offset: Int) -> Self:
        """Builds a parse error at `offset`, computing one-based line and col."""
        var bytes = input.as_bytes()
        var clamped = min(offset, len(bytes))
        while clamped > 0 and clamped < len(bytes) and (bytes[clamped] & 0xC0) == 0x80:
            clamped -= 1
        var line = 1
        var col = 1
        for i in range(clamped):
            var b = bytes[i]
            if b == 10:
                line += 1
                col = 1
            elif b != 13 and (b & 0xC0) != 0x80:
                col += 1
        return Self(kind, clamped, line, col)

    @staticmethod
    def synthetic(kind: TomlErrorKind) -> Self:
        return Self(kind, 0, 1, 1)

    def __eq__(self, other: Self) -> Bool:
        return (
            self.kind == other.kind
            and self.offset == other.offset
            and self.line == other.line
            and self.col == other.col
        )

    def message(self) -> String:
        match self.kind:
            case TomlErrorKind.InvalidRootValue | TomlErrorKind.InvalidPath | TomlErrorKind.NotATable | TomlErrorKind.UnsupportedEdit:
                return self.kind.message()
            case _:
                return String(
                    self.kind.message(), " at line ", self.line, ", column ", self.col, " (byte ", self.offset, ")"
                )

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message())
