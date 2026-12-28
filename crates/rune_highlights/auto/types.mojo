# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto.rs (types and token ids)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lang::AUTO state and token types: token ids, runs, line/scan states and the single-quote probe states.

`Option<usize>` budgets are `Int` with `NO_LIMIT` (-1) standing for `None`.
"""

from rune_highlights.token import Token

comptime NO_LIMIT = -1
# Rust `u32::MAX`, used as the packed "no blocker" value in `LexCtx`.
comptime NO_BLOCKER = 4294967295

comptime TOK_ATTRIBUTE = Token(1)
comptime TOK_COMMENT = Token(4)
comptime TOK_COMMENT_DOC = Token(5)
comptime TOK_CONSTANT = Token(6)
comptime TOK_CONSTANT_BUILTIN = Token(7)
comptime TOK_FUNCTION = Token(14)
comptime TOK_KEYWORD = Token(17)
comptime TOK_KEYWORD_CONTROL = Token(18)
comptime TOK_LABEL = Token(22)
comptime TOK_NUMBER = Token(24)
comptime TOK_OPERATOR = Token(25)
comptime TOK_PREPROC = Token(27)
comptime TOK_PUNCT_BRACKET = Token(32)
comptime TOK_PUNCT_DELIMITER = Token(35)
comptime TOK_STRING = Token(44)
comptime TOK_STRING_ESCAPE = Token(45)
comptime TOK_TYPE = Token(55)
comptime TOK_VARIABLE = Token(58)


@fieldwise_init
struct AutoRun(Copyable, ImplicitlyCopyable):
    """A line-relative token run (`start < end`, UTF-8 byte offsets)."""

    var start: Int
    var end: Int
    var token: Token


@fieldwise_init
struct BlockDepth(Copyable, ImplicitlyCopyable):
    """Payload of a nested block comment: `depth >= 1` (saturating at 255) and whether it is a doc comment."""

    var depth: UInt8
    var doc: Bool


union LineState(Copyable, ImplicitlyCopyable):
    """Cross-line lexical state in Lang::AUTO."""

    case Normal()
    case BlockComment(BlockDepth)
    case TripleDoubleQuote()
    case TripleSingleQuote()
    case BacktickString()
    case RawDoubleQuote(UInt8)


enum CharTailMode(Copyable, ImplicitlyCopyable):
    case Normal
    case DoubleQuote
    case FindQuote


@fieldwise_init
struct CloseProbe(Copyable, ImplicitlyCopyable):
    var ident_end: Int
    var probe: Int
    var last_blocker: Int


@fieldwise_init
struct CharTailProbe(Copyable, ImplicitlyCopyable):
    var ident_end: Int
    var close: Int
    var last_blocker: Int
    var probe: Int
    var mode: CharTailMode


union SingleQuoteProbe(Copyable, ImplicitlyCopyable):
    """Resumable lookahead for telling `'ident` lifetimes from `'...'` strings."""

    case Ident(Int)
    case Close(CloseProbe)
    case CharTail(CharTailProbe)


union ScanState(Copyable, ImplicitlyCopyable):
    """Sub-line resumable scanner state."""

    case Line(LineState)
    case SingleLineDoubleQuote()
    case SingleLineSingleQuote(Int)
    case SingleLineSingleQuoteProbe(SingleQuoteProbe)
    case SingleLineLabel(Int)
    case SingleLineComment(Bool)


def scan_normal() -> ScanState:
    return ScanState.Line(LineState.Normal())


def finish_line(state: ScanState) -> LineState:
    """The line state carried to the next line."""
    match state:
        case ScanState.Line(ls):
            return ls
        case ScanState.SingleLineDoubleQuote():
            return LineState.Normal()
        case ScanState.SingleLineSingleQuote(_):
            return LineState.Normal()
        case ScanState.SingleLineSingleQuoteProbe(_):
            return LineState.Normal()
        case ScanState.SingleLineLabel(_):
            return LineState.Normal()
        case ScanState.SingleLineComment(_):
            return LineState.Normal()


def is_line_normal(state: ScanState) -> Bool:
    match state:
        case ScanState.Line(ls):
            match ls:
                case LineState.Normal():
                    return True
                case _:
                    return False
        case _:
            return False


@fieldwise_init
struct LexCtx(Copyable, ImplicitlyCopyable):
    """Intra-line context kept across sub-line budget slices (Rust `LexCtx`, default all false/zero)."""

    var after_fn_kw: Bool
    var after_dot: Bool
    var in_lifetime_params: Bool
    var prev_non_ws: UInt8
    var no_sq_close: Bool
    var sq_close_opens_char: Bool
    var sq_blocker_checked: Bool
    var no_close_bracket_before: Int
    var sq_next_close: Int
    var sq_last_blocker: Int

    def __init__(out self):
        self.after_fn_kw = False
        self.after_dot = False
        self.in_lifetime_params = False
        self.prev_non_ws = 0
        self.no_sq_close = False
        self.sq_close_opens_char = False
        self.sq_blocker_checked = False
        self.no_close_bracket_before = 0
        self.sq_next_close = 0
        self.sq_last_blocker = 0

    def advance(self, prev_non_ws: UInt8) -> LexCtx:
        var s = self
        s.after_fn_kw = False
        s.after_dot = False
        if (
            prev_non_ws == UInt8(ord(">"))
            or prev_non_ws == UInt8(ord(";"))
            or prev_non_ws == UInt8(ord("{"))
            or prev_non_ws == UInt8(ord("}"))
            or prev_non_ws == UInt8(ord("("))
            or prev_non_ws == UInt8(ord(")"))
        ):
            s.in_lifetime_params = False
        s.prev_non_ws = prev_non_ws
        return s

    def advance_fn(self, after_fn_kw: Bool, prev_non_ws: UInt8) -> LexCtx:
        var s = self
        s.after_fn_kw = after_fn_kw
        s.after_dot = False
        s.prev_non_ws = prev_non_ws
        return s

    def advance_dot(self) -> LexCtx:
        var s = self
        s.after_fn_kw = False
        s.after_dot = True
        s.prev_non_ws = UInt8(ord("."))
        return s
