# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Typed error reporting for JSON parsing and writing.

Deviation: `Display` is `message()` (kind) and `describe()` (kind with position); the
Rust `#[non_exhaustive]` attribute has no Mojo equivalent. Writer errors use the same
`offset 0, line 1, col 1` convention as upstream.
"""


enum JsonErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case UnexpectedEof
    case TrailingCharacters
    case ExpectedColon
    case ExpectedCommaOrEnd
    case ExpectedObjectKey
    case ExpectedValue
    case UnterminatedString
    case UnescapedControlChar
    case InvalidEscape
    case InvalidUnicodeEscape
    case LoneSurrogate
    case InvalidNumber
    case NumberOutOfRange
    case InvalidLiteral
    case MaxDepthExceeded
    case MaxValuesExceeded
    case DuplicateKey
    case NonFiniteFloat
    case InvalidWriterState

    def name(self) -> String:
        """Rust Debug name of the variant (used by the golden driver)."""
        match self:
            case Self.UnexpectedEof:
                return "UnexpectedEof"
            case Self.TrailingCharacters:
                return "TrailingCharacters"
            case Self.ExpectedColon:
                return "ExpectedColon"
            case Self.ExpectedCommaOrEnd:
                return "ExpectedCommaOrEnd"
            case Self.ExpectedObjectKey:
                return "ExpectedObjectKey"
            case Self.ExpectedValue:
                return "ExpectedValue"
            case Self.UnterminatedString:
                return "UnterminatedString"
            case Self.UnescapedControlChar:
                return "UnescapedControlChar"
            case Self.InvalidEscape:
                return "InvalidEscape"
            case Self.InvalidUnicodeEscape:
                return "InvalidUnicodeEscape"
            case Self.LoneSurrogate:
                return "LoneSurrogate"
            case Self.InvalidNumber:
                return "InvalidNumber"
            case Self.NumberOutOfRange:
                return "NumberOutOfRange"
            case Self.InvalidLiteral:
                return "InvalidLiteral"
            case Self.MaxDepthExceeded:
                return "MaxDepthExceeded"
            case Self.MaxValuesExceeded:
                return "MaxValuesExceeded"
            case Self.DuplicateKey:
                return "DuplicateKey"
            case Self.NonFiniteFloat:
                return "NonFiniteFloat"
            case Self.InvalidWriterState:
                return "InvalidWriterState"

    def message(self) -> String:
        match self:
            case Self.UnexpectedEof:
                return "unexpected end of input"
            case Self.TrailingCharacters:
                return "trailing characters after JSON value"
            case Self.ExpectedColon:
                return "expected ':' after object key"
            case Self.ExpectedCommaOrEnd:
                return "expected ',' or closing delimiter"
            case Self.ExpectedObjectKey:
                return "expected string key in object"
            case Self.ExpectedValue:
                return "expected JSON value"
            case Self.UnterminatedString:
                return "unterminated string literal"
            case Self.UnescapedControlChar:
                return "unescaped control character in string"
            case Self.InvalidEscape:
                return "invalid escape sequence in string"
            case Self.InvalidUnicodeEscape:
                return "invalid \\uXXXX escape sequence"
            case Self.LoneSurrogate:
                return "unpaired UTF-16 surrogate in string"
            case Self.InvalidNumber:
                return "invalid JSON number"
            case Self.NumberOutOfRange:
                return "number out of finite f64 range"
            case Self.InvalidLiteral:
                return "invalid JSON literal"
            case Self.MaxDepthExceeded:
                return "maximum nesting depth exceeded"
            case Self.MaxValuesExceeded:
                return "maximum JSON value count exceeded"
            case Self.DuplicateKey:
                return "duplicate key in JSON object"
            case Self.NonFiniteFloat:
                return "cannot serialize non-finite float (NaN or infinity)"
            case Self.InvalidWriterState:
                return "invalid JSON writer state"


struct JsonError(Copyable, Equatable, ImplicitlyCopyable, Writable):
    """Offset is a zero-based UTF-8 byte offset; line and col are one-based (col counts
    Unicode scalar values). Writer errors have offset 0, line 1, col 1."""

    var kind: JsonErrorKind
    var offset: Int
    var line: Int
    var col: Int

    def __init__(out self, kind: JsonErrorKind, offset: Int, line: Int, col: Int):
        self.kind = kind
        self.offset = offset
        self.line = line
        self.col = col

    @staticmethod
    def at(kind: JsonErrorKind, input: List[UInt8], offset: Int) -> JsonError:
        """Builds a parse error at `offset` (clamped to a char boundary), computing line and col."""
        var clamped = min(offset, len(input))
        while clamped > 0 and clamped < len(input) and (input[clamped] & 0xC0) == 0x80:
            clamped -= 1
        var line = 1
        var col = 1
        for i in range(clamped):
            var b = input[i]
            if (b & 0xC0) == 0x80:
                continue  # continuation byte: not a new scalar value
            if b == 10:
                line += 1
                col = 1
            else:
                col += 1
        return JsonError(kind, clamped, line, col)

    @staticmethod
    def writer(kind: JsonErrorKind) -> JsonError:
        return JsonError(kind, 0, 1, 1)

    def __eq__(self, other: Self) -> Bool:
        return (
            self.kind == other.kind
            and self.offset == other.offset
            and self.line == other.line
            and self.col == other.col
        )

    def describe(self) -> String:
        """Rust Display for JsonError."""
        if self.kind == JsonErrorKind.NonFiniteFloat or self.kind == JsonErrorKind.InvalidWriterState:
            return self.kind.message()
        return (
            self.kind.message()
            + " at line "
            + String(self.line)
            + ", column "
            + String(self.col)
            + " (byte "
            + String(self.offset)
            + ")"
        )

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.describe())
