# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/lexer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-dependency WGSL lexer with line/column diagnostics and nested block comment support.

The SWAR word scanners and the thread-local RawToken pool are dropped: plain byte loops give
identical results, and each call returns a fresh List. WgslError lives here (not in lib.mojo)
because it carries a Span and lib.mojo imports this module."""


@fieldwise_init
struct Span(Copyable, Defaultable, Equatable, ImplicitlyCopyable, Writable):
    """Source span in byte offsets + 1-based (line, col)."""

    var start: Int
    var end: Int
    var line: Int
    var col: Int

    def __init__(out self):
        self.start = 0
        self.end = 0
        self.line = 0
        self.col = 0

    def __eq__(self, other: Self) -> Bool:
        return (
            self.start == other.start
            and self.end == other.end
            and self.line == other.line
            and self.col == other.col
        )

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.line, ":", self.col)


@fieldwise_init
struct WgslError(Copyable, Writable):
    """Diagnostic error produced during WGSL lexing, parsing, validation, or backend emission."""

    var has_span: Bool
    var span: Span
    var message: String

    @staticmethod
    def msg(message: String) -> WgslError:
        return WgslError(False, Span(), message)

    @staticmethod
    def at(span: Span, message: String) -> WgslError:
        return WgslError(True, span, message)

    def write_to(self, mut writer: Some[Writer]):
        if self.has_span:
            writer.write("wgsl error at ", self.span, ": ", self.message)
        else:
            writer.write("wgsl error: ", self.message)


enum TokenKind(Copyable, ImplicitlyCopyable, Equatable):
    """WGSL lexical token kind."""

    case Ident
    case IntLit
    case FloatLit
    # Delimiters
    case LParen
    case RParen
    case LBrace
    case RBrace
    case LBracket
    case RBracket
    # Punctuation
    case At
    case Colon
    case Semi
    case Comma
    case Dot
    case Arrow
    # Assignment / operators
    case Eq
    case EqEq
    case Bang
    case BangEq
    case Lt
    case LtEq
    case Shl
    case ShlEq
    case Gt
    case GtEq
    case Shr
    case ShrEq
    case Plus
    case PlusPlus
    case PlusEq
    case Minus
    case MinusMinus
    case MinusEq
    case Star
    case StarEq
    case Slash
    case SlashEq
    case Percent
    case PercentEq
    case Amp
    case AmpAmp
    case AmpEq
    case Pipe
    case PipePipe
    case PipeEq
    case Caret
    case CaretEq
    case Tilde
    case Eof


def kind_name(kind: TokenKind) -> String:
    """Variant name, identical to the Rust Debug output of TokenKind."""
    match kind:
        case TokenKind.Ident:
            return "Ident"
        case TokenKind.IntLit:
            return "IntLit"
        case TokenKind.FloatLit:
            return "FloatLit"
        case TokenKind.LParen:
            return "LParen"
        case TokenKind.RParen:
            return "RParen"
        case TokenKind.LBrace:
            return "LBrace"
        case TokenKind.RBrace:
            return "RBrace"
        case TokenKind.LBracket:
            return "LBracket"
        case TokenKind.RBracket:
            return "RBracket"
        case TokenKind.At:
            return "At"
        case TokenKind.Colon:
            return "Colon"
        case TokenKind.Semi:
            return "Semi"
        case TokenKind.Comma:
            return "Comma"
        case TokenKind.Dot:
            return "Dot"
        case TokenKind.Arrow:
            return "Arrow"
        case TokenKind.Eq:
            return "Eq"
        case TokenKind.EqEq:
            return "EqEq"
        case TokenKind.Bang:
            return "Bang"
        case TokenKind.BangEq:
            return "BangEq"
        case TokenKind.Lt:
            return "Lt"
        case TokenKind.LtEq:
            return "LtEq"
        case TokenKind.Shl:
            return "Shl"
        case TokenKind.ShlEq:
            return "ShlEq"
        case TokenKind.Gt:
            return "Gt"
        case TokenKind.GtEq:
            return "GtEq"
        case TokenKind.Shr:
            return "Shr"
        case TokenKind.ShrEq:
            return "ShrEq"
        case TokenKind.Plus:
            return "Plus"
        case TokenKind.PlusPlus:
            return "PlusPlus"
        case TokenKind.PlusEq:
            return "PlusEq"
        case TokenKind.Minus:
            return "Minus"
        case TokenKind.MinusMinus:
            return "MinusMinus"
        case TokenKind.MinusEq:
            return "MinusEq"
        case TokenKind.Star:
            return "Star"
        case TokenKind.StarEq:
            return "StarEq"
        case TokenKind.Slash:
            return "Slash"
        case TokenKind.SlashEq:
            return "SlashEq"
        case TokenKind.Percent:
            return "Percent"
        case TokenKind.PercentEq:
            return "PercentEq"
        case TokenKind.Amp:
            return "Amp"
        case TokenKind.AmpAmp:
            return "AmpAmp"
        case TokenKind.AmpEq:
            return "AmpEq"
        case TokenKind.Pipe:
            return "Pipe"
        case TokenKind.PipePipe:
            return "PipePipe"
        case TokenKind.PipeEq:
            return "PipeEq"
        case TokenKind.Caret:
            return "Caret"
        case TokenKind.CaretEq:
            return "CaretEq"
        case TokenKind.Tilde:
            return "Tilde"
        case TokenKind.Eof:
            return "Eof"


@fieldwise_init
struct Token(Copyable):
    """One scanned WGSL token; text is the source slice `source[span.start:span.end]`."""

    var kind: TokenKind
    var text: String
    var span: Span


@fieldwise_init
struct RawToken(Copyable):
    """Token without its text; the text is recovered from the span."""

    var kind: TokenKind
    var span: Span


def _bytes(source: String) -> List[UInt8]:
    """Owned copy of the UTF-8 bytes (the name Span is taken by the span struct)."""
    var out = List[UInt8]()
    for b in source.as_bytes():
        out.append(b)
    return out^


def _at(bytes: List[UInt8], i: Int) -> Int:
    """Byte at i as Int, or 0 past the end (0 matches no class and no operator)."""
    if i < len(bytes):
        return Int(bytes[i])
    return 0


def _is_alpha(b: Int) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: Int) -> Bool:
    return b >= 48 and b <= 57


def _is_hex(b: Int) -> Bool:
    return _is_digit(b) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)


def _is_ident_start(b: Int) -> Bool:
    return _is_alpha(b) or b == 95


def _is_ident_cont(b: Int) -> Bool:
    return _is_alpha(b) or b == 95 or _is_digit(b)


def _is_dot_stop(b: Int) -> Bool:
    """ASCII letters outside e|E|f|h that stop `2.x` from consuming `.` as a float dot."""
    return _is_alpha(b) and not (b == 101 or b == 69 or b == 102 or b == 104)


def _single_char_token(b: Int) -> Optional[TokenKind]:
    """Unambiguous 1-byte delimiters/punctuation, checked after the `.digit` float branch."""
    if b == 40:
        return TokenKind.LParen
    if b == 41:
        return TokenKind.RParen
    if b == 123:
        return TokenKind.LBrace
    if b == 125:
        return TokenKind.RBrace
    if b == 91:
        return TokenKind.LBracket
    if b == 93:
        return TokenKind.RBracket
    if b == 64:
        return TokenKind.At
    if b == 58:
        return TokenKind.Colon
    if b == 59:
        return TokenKind.Semi
    if b == 44:
        return TokenKind.Comma
    if b == 46:
        return TokenKind.Dot
    if b == 126:
        return TokenKind.Tilde
    return None


def _operator(b: Int, b1: Int, b2: Int) -> Tuple[TokenKind, Int]:
    """Operator at the current byte: (kind, byte length). Length 0 means no operator matched."""
    if b == 60 and b1 == 60 and b2 == 61:
        return (TokenKind.ShlEq, 3)
    if b == 62 and b1 == 62 and b2 == 61:
        return (TokenKind.ShrEq, 3)
    if b == 45 and b1 == 62:
        return (TokenKind.Arrow, 2)
    if b == 61 and b1 == 61:
        return (TokenKind.EqEq, 2)
    if b == 33 and b1 == 61:
        return (TokenKind.BangEq, 2)
    if b == 60 and b1 == 61:
        return (TokenKind.LtEq, 2)
    if b == 60 and b1 == 60:
        return (TokenKind.Shl, 2)
    if b == 62 and b1 == 61:
        return (TokenKind.GtEq, 2)
    if b == 62 and b1 == 62:
        return (TokenKind.Shr, 2)
    if b == 43 and b1 == 43:
        return (TokenKind.PlusPlus, 2)
    if b == 43 and b1 == 61:
        return (TokenKind.PlusEq, 2)
    if b == 45 and b1 == 45:
        return (TokenKind.MinusMinus, 2)
    if b == 45 and b1 == 61:
        return (TokenKind.MinusEq, 2)
    if b == 42 and b1 == 61:
        return (TokenKind.StarEq, 2)
    if b == 47 and b1 == 61:
        return (TokenKind.SlashEq, 2)
    if b == 37 and b1 == 61:
        return (TokenKind.PercentEq, 2)
    if b == 38 and b1 == 38:
        return (TokenKind.AmpAmp, 2)
    if b == 38 and b1 == 61:
        return (TokenKind.AmpEq, 2)
    if b == 124 and b1 == 124:
        return (TokenKind.PipePipe, 2)
    if b == 124 and b1 == 61:
        return (TokenKind.PipeEq, 2)
    if b == 94 and b1 == 61:
        return (TokenKind.CaretEq, 2)
    if b == 61:
        return (TokenKind.Eq, 1)
    if b == 33:
        return (TokenKind.Bang, 1)
    if b == 60:
        return (TokenKind.Lt, 1)
    if b == 62:
        return (TokenKind.Gt, 1)
    if b == 43:
        return (TokenKind.Plus, 1)
    if b == 45:
        return (TokenKind.Minus, 1)
    if b == 42:
        return (TokenKind.Star, 1)
    if b == 47:
        return (TokenKind.Slash, 1)
    if b == 37:
        return (TokenKind.Percent, 1)
    if b == 38:
        return (TokenKind.Amp, 1)
    if b == 124:
        return (TokenKind.Pipe, 1)
    if b == 94:
        return (TokenKind.Caret, 1)
    return (TokenKind.Eof, 0)


def _utf8_len(b: Int) -> Int:
    if b < 0x80:
        return 1
    if (b >> 5) == 6:
        return 2
    if (b >> 4) == 14:
        return 3
    if (b >> 3) == 30:
        return 4
    return 1


def _slice_text(bytes: List[UInt8], start: Int, end: Int) -> String:
    var chunk = List[UInt8]()
    for k in range(start, end):
        chunk.append(bytes[k])
    return String(unsafe_from_utf8=chunk)


def tokenize_raw(source: String) raises WgslError -> List[RawToken]:
    """Tokenizes `source` into RawTokens ending with TokenKind.Eof."""
    var bytes = _bytes(source)
    var n = len(bytes)
    var out = List[RawToken]()
    var i = 0
    var line = 1
    var col = 1

    while i < n:
        var b = Int(bytes[i])
        # Horizontal whitespace (space and tab; 0x0B/0x0C stay unexpected characters).
        if b == 32 or b == 9:
            while i < n and (bytes[i] == 32 or bytes[i] == 9):
                i += 1
                col += 1
            continue
        # Line breaks: `\r\n` is one newline, bare `\r` is a newline.
        if b == 13:
            i += 2 if _at(bytes, i + 1) == 10 and i + 1 < n else 1
            line += 1
            col = 1
            continue
        if b == 10:
            i += 1
            line += 1
            col = 1
            continue
        # Line comment
        if b == 47 and _at(bytes, i + 1) == 47 and i + 1 < n:
            i += 2
            col += 2
            while i < n and bytes[i] != 10 and bytes[i] != 13:
                if (Int(bytes[i]) & 0xC0) != 0x80:
                    col += 1
                i += 1
            continue
        # Nested block comment
        if b == 47 and _at(bytes, i + 1) == 42 and i + 1 < n:
            var start_span = Span(i, i + 2, line, col)
            i += 2
            col += 2
            var depth = 1
            while i < n and depth > 0:
                var c = Int(bytes[i])
                if c == 47 and _at(bytes, i + 1) == 42 and i + 1 < n:
                    depth += 1
                    i += 2
                    col += 2
                elif c == 42 and _at(bytes, i + 1) == 47 and i + 1 < n:
                    depth -= 1
                    i += 2
                    col += 2
                elif c == 13:
                    i += 2 if _at(bytes, i + 1) == 10 and i + 1 < n else 1
                    line += 1
                    col = 1
                elif c == 10:
                    i += 1
                    line += 1
                    col = 1
                else:
                    if (c & 0xC0) != 0x80:
                        col += 1
                    i += 1
            if depth > 0:
                raise WgslError.at(start_span, "unterminated block comment")
            continue

        var start = i
        var start_col = col

        # Identifier / keyword
        if _is_ident_start(b):
            i += 1
            while i < n and _is_ident_cont(Int(bytes[i])):
                i += 1
            col += i - start
            out.append(RawToken(TokenKind.Ident, Span(start, i, line, start_col)))
            continue

        # Numeric literal (hex, decimal int, or float)
        if _is_digit(b) or (b == 46 and i + 1 < n and _is_digit(Int(bytes[i + 1]))):
            var is_float = b == 46
            if b == 48 and i + 1 < n and (bytes[i + 1] == 120 or bytes[i + 1] == 88):
                i += 2
                while i < n and _is_hex(Int(bytes[i])):
                    i += 1
                if i < n and (bytes[i] == 117 or bytes[i] == 105):
                    i += 1
            else:
                while i < n and _is_digit(Int(bytes[i])):
                    i += 1
                if i < n and bytes[i] == 46 and not (i + 1 < n and _is_dot_stop(Int(bytes[i + 1]))):
                    is_float = True
                    i += 1
                    while i < n and _is_digit(Int(bytes[i])):
                        i += 1
                if i < n and (bytes[i] == 101 or bytes[i] == 69):
                    is_float = True
                    i += 1
                    if i < n and (bytes[i] == 43 or bytes[i] == 45):
                        i += 1
                    while i < n and _is_digit(Int(bytes[i])):
                        i += 1
                if i < n:
                    var s = Int(bytes[i])
                    if s == 102 or s == 104:
                        is_float = True
                        i += 1
                    elif (s == 117 or s == 105) and not is_float:
                        i += 1
            col += i - start
            var kind = TokenKind.FloatLit if is_float else TokenKind.IntLit
            out.append(RawToken(kind, Span(start, i, line, start_col)))
            continue

        # Unambiguous single-character delimiters / punctuation
        var single = _single_char_token(b)
        if single:
            i += 1
            col += 1
            out.append(RawToken(single.value(), Span(start, i, line, start_col)))
            continue

        # Operators & multi-character punctuation
        var op = _operator(b, _at(bytes, i + 1), _at(bytes, i + 2))
        if op[1] == 0:
            var clen = _utf8_len(b)
            var ch = _slice_text(bytes, i, min(i + clen, n))
            raise WgslError.at(
                Span(start, i + clen, line, start_col),
                "unexpected character '" + ch + "'",
            )
        i += op[1]
        col += op[1]
        out.append(RawToken(op[0], Span(start, i, line, start_col)))

    out.append(RawToken(TokenKind.Eof, Span(n, n, line, col)))
    return out^


def tokenize(source: String) raises WgslError -> List[Token]:
    """Tokenizes `source` into a flat list terminated by TokenKind.Eof."""
    var bytes = _bytes(source)
    var raw = tokenize_raw(source)
    var out = List[Token]()
    for t in raw:
        out.append(Token(t.kind, _slice_text(bytes, t.span.start, t.span.end), t.span))
    return out^
