# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Universal zero-dependency lexical fallback highlighter (`Lang::AUTO`).

`highlight_auto` is Rust's stateless one-shot `auto::highlight_into` (the path `Highlighter::highlight`
takes for `Lang::AUTO`): every line is lexed from `Normal` state with the line state carried across
line ends. Token runs carry absolute byte offsets into the source. The sub-line budget (`max_bytes`)
is kept for the session port; the session's `None` output mode is not ported.
"""

from rune_highlights.token import Token, token_none
from rune_highlights.session_types import LineEnding
from rune_highlights.auto.types import (
    AutoRun,
    BlockDepth,
    LexCtx,
    LineState,
    NO_LIMIT,
    ScanState,
    SingleQuoteProbe,
    TOK_ATTRIBUTE,
    TOK_COMMENT,
    TOK_COMMENT_DOC,
    TOK_CONSTANT,
    TOK_FUNCTION,
    TOK_NUMBER,
    TOK_OPERATOR,
    TOK_PREPROC,
    TOK_PUNCT_BRACKET,
    TOK_PUNCT_DELIMITER,
    TOK_LABEL,
    TOK_STRING,
    TOK_VARIABLE,
    finish_line,
    is_line_normal,
    scan_normal,
)
from rune_highlights.auto.chars import (
    B,
    bytes_of,
    char_len_or_one,
    floor_or_ceil_char_boundary,
    is_ascii_digit,
    is_ascii_ident_start,
    is_ascii_whitespace,
    is_value_end_byte,
    is_xid_start_at,
    push_run,
)
from rune_highlights.auto.keywords import KeywordTable, build_keyword_table, plain_tags
from rune_highlights.auto.scan import (
    classify_ident,
    find_either_byte,
    is_call_suffix,
    scan_ascii_or_unicode_ident,
    scan_block_comment,
    scan_ident_from,
    scan_number,
    scan_strict_ident,
    try_hash_attribute,
    try_hash_directive,
    try_hex_color,
)
from rune_highlights.auto.quotes import (
    resume_single_quote_probe,
    scan_double_quote,
    scan_multiline_string,
    scan_raw_double_quote,
    scan_single_quote,
    scan_single_quote_or_lifetime,
    try_prefixed_literal,
)


def get_is(b: List[UInt8], idx: Int, c: UInt8) -> Bool:
    """Rust `bytes.get(idx) == Some(&c)`."""
    return idx < len(b) and b[idx] == c


def next_line_span(b: List[UInt8], from_i: Int) -> Tuple[Int, Int, LineEnding]:
    """`(line_end, next_line_start, ending)` for the line starting at `from_i`."""
    var n = len(b)
    if from_i >= n:
        return (n, n, LineEnding.NoEnding)
    var i = find_either_byte(b, from_i, B("\n"), B("\r"))
    if i >= n:
        return (n, n, LineEnding.NoEnding)
    if b[i] == B("\n"):
        return (i, i + 1, LineEnding.Lf)
    if get_is(b, i + 1, B("\n")):
        return (i, i + 2, LineEnding.Crlf)
    return (i, i + 1, LineEnding.Cr)


def lex_line_slice(
    imm b: List[UInt8],
    start_byte: Int,
    var state: ScanState,
    var ctx: LexCtx,
    max_bytes: Int,
    mut out: List[AutoRun],
    imm kt: KeywordTable,
) -> Tuple[Int, ScanState, LexCtx]:
    """Lexes `b` from `start_byte` in `state`, stopping at the end or once `max_bytes` bytes (on a
    token boundary) have been scanned; returns `(next_i, state, ctx)`."""
    var n = len(b)
    var i = start_byte
    var probe_bytes = 0

    while i < n:
        var advanced = i - start_byte
        if max_bytes != NO_LIMIT and (advanced > 0 or probe_bytes > 0) and advanced + probe_bytes >= max_bytes:
            break
        var step_max = NO_LIMIT
        var probe_limit = NO_LIMIT
        if max_bytes != NO_LIMIT:
            step_max = max(max_bytes - probe_bytes, 0)
            probe_limit = max(max_bytes - advanced, 0)

        match state:
            case ScanState.Line(ls):
                match ls:
                    case LineState.BlockComment(bd):
                        var r = scan_block_comment(b, i, start_byte, bd.depth, bd.doc, step_max, out)
                        i = r[0]
                        state = r[1]
                        if is_line_normal(state):
                            ctx.after_fn_kw = False
                            ctx.after_dot = False
                    case LineState.TripleDoubleQuote():
                        var r = scan_multiline_string(b, i, start_byte, ls, step_max, out)
                        i = r[0]
                        state = r[1]
                        if is_line_normal(state):
                            ctx = ctx.advance(B('"'))
                    case LineState.TripleSingleQuote():
                        var r = scan_multiline_string(b, i, start_byte, ls, step_max, out)
                        i = r[0]
                        state = r[1]
                        if is_line_normal(state):
                            ctx = ctx.advance(B('"'))
                    case LineState.BacktickString():
                        var r = scan_multiline_string(b, i, start_byte, ls, step_max, out)
                        i = r[0]
                        state = r[1]
                        if is_line_normal(state):
                            ctx = ctx.advance(B('"'))
                    case LineState.RawDoubleQuote(hashes):
                        var r = scan_raw_double_quote(b, i, start_byte, hashes, step_max, out)
                        i = r[0]
                        state = r[1]
                        if is_line_normal(state):
                            ctx = ctx.advance(B('"'))
                    case LineState.Normal():
                        var c = b[i]
                        if is_ascii_whitespace(c):
                            i += 1
                            while i < n and is_ascii_whitespace(b[i]):
                                if step_max != NO_LIMIT and i - start_byte >= step_max:
                                    break
                                i += 1
                            continue

                        if c == B("/"):
                            if get_is(b, i + 1, B("/")):
                                var doc = (get_is(b, i + 2, B("/")) and not get_is(b, i + 3, B("/"))) or get_is(
                                    b, i + 2, B("!")
                                )
                                state = ScanState.SingleLineComment(doc)
                                continue
                            if get_is(b, i + 1, B("*")):
                                var doc = get_is(b, i + 2, B("!")) or (
                                    get_is(b, i + 2, B("*"))
                                    and not (get_is(b, i + 3, B("*")) or get_is(b, i + 3, B("/")))
                                )
                                var tok = TOK_COMMENT_DOC if doc else TOK_COMMENT
                                push_run(out, i, i + 2, tok)
                                i += 2
                                state = ScanState.Line(LineState.BlockComment(BlockDepth(1, doc)))
                                continue

                        if (
                            c == B("-")
                            and get_is(b, i + 1, B("-"))
                            and not (i > 0 and is_value_end_byte(b[i - 1]))
                            and (
                                i + 2 >= n
                                or b[i + 2] == B(" ")
                                or b[i + 2] == B("\t")
                                or b[i + 2] == B("-")
                                or b[i + 2] == B("!")
                                or b[i + 2] == B("|")
                            )
                        ):
                            var doc = get_is(b, i + 2, B("!")) or get_is(b, i + 2, B("|"))
                            state = ScanState.SingleLineComment(doc)
                            continue

                        if c == B("#"):
                            var attr_end = try_hash_attribute(b, i, ctx)
                            if attr_end >= 0:
                                push_run(out, i, attr_end, TOK_ATTRIBUTE)
                                ctx = ctx.advance(b[attr_end - 1])
                                i = attr_end
                                continue
                            if i == 0 and get_is(b, 1, B("!")):
                                state = ScanState.SingleLineComment(False)
                                continue
                            var hex_end = try_hex_color(b, i)
                            if hex_end >= 0:
                                push_run(out, i, hex_end, TOK_NUMBER)
                                ctx = ctx.advance(b[hex_end - 1])
                                i = hex_end
                                continue
                            if i == 0 or is_ascii_whitespace(b[i - 1]):
                                var d = try_hash_directive(b, i, kt)
                                if d[0] >= 0:
                                    var dir_end = d[0]
                                    push_run(out, i, dir_end, TOK_ATTRIBUTE if d[1] else TOK_PREPROC)
                                    ctx = ctx.advance(b[dir_end - 1])
                                    i = dir_end
                                else:
                                    state = ScanState.SingleLineComment(False)
                                continue
                            push_run(out, i, i + 1, TOK_OPERATOR)
                            ctx = ctx.advance(B("#"))
                            i += 1
                            continue

                        if c == B("@"):
                            var ident_end = scan_strict_ident(b, i + 1)
                            if ident_end > i + 1:
                                push_run(out, i, ident_end, TOK_ATTRIBUTE)
                                ctx = ctx.advance(b[ident_end - 1])
                                i = ident_end
                                continue
                            if ctx.prev_non_ws == 0 and (get_is(b, i + 1, B("(")) or get_is(b, i + 1, B("["))):
                                push_run(out, i, i + 1, TOK_ATTRIBUTE)
                            else:
                                push_run(out, i, i + 1, TOK_OPERATOR)
                            ctx = ctx.advance(B("@"))
                            i += 1
                            continue

                        if c == B('"'):
                            if i + 2 < n and b[i + 1] == B('"') and b[i + 2] == B('"'):
                                push_run(out, i, i + 3, TOK_STRING)
                                i += 3
                                state = ScanState.Line(LineState.TripleDoubleQuote())
                            else:
                                push_run(out, i, i + 1, TOK_STRING)
                                i += 1
                                state = ScanState.SingleLineDoubleQuote()
                            continue
                        if c == B("`"):
                            push_run(out, i, i + 1, TOK_STRING)
                            i += 1
                            state = ScanState.Line(LineState.BacktickString())
                            continue
                        if c == B("'"):
                            if i + 2 < n and b[i + 1] == B("'") and b[i + 2] == B("'"):
                                push_run(out, i, i + 3, TOK_STRING)
                                i += 3
                                state = ScanState.Line(LineState.TripleSingleQuote())
                                continue
                            var r = scan_single_quote_or_lifetime(b, i, ctx, probe_limit, probe_bytes, out)
                            i = r[0]
                            state = r[1]
                            if is_line_normal(state) and i > 0:
                                ctx = ctx.advance(b[i - 1])
                            continue

                        if is_ascii_digit(c):
                            var num_end = scan_number(b, i)
                            push_run(out, i, num_end, TOK_NUMBER)
                            ctx = ctx.advance(b[num_end - 1])
                            i = num_end
                            continue

                        if c == B("$"):
                            if get_is(b, i + 1, B('"')):
                                push_run(out, i, i + 2, TOK_STRING)
                                i += 2
                                state = ScanState.SingleLineDoubleQuote()
                                continue
                            var ident_end = scan_strict_ident(b, i + 1)
                            if ident_end > i + 1:
                                var tok = TOK_FUNCTION if is_call_suffix(b, ident_end) else TOK_VARIABLE
                                push_run(out, i, ident_end, tok)
                                ctx = ctx.advance(b[ident_end - 1])
                                i = ident_end
                                continue
                            push_run(out, i, i + 1, TOK_OPERATOR)
                            ctx = ctx.advance(B("$"))
                            i += 1
                            continue

                        if c == B("r") or c == B("b") or c == B("c") or c == B("f"):
                            var p = try_prefixed_literal(b, i, ctx, out)
                            if p[0]:
                                i = p[1]
                                state = p[2]
                                if is_line_normal(state):
                                    ctx = ctx.advance(b[i - 1])
                                continue

                        if is_ascii_ident_start(c):
                            var end = scan_ascii_or_unicode_ident(b, i)
                            var hit = classify_ident(bytes_of(b, i, end), b, end, ctx, kt)
                            push_run(out, i, end, hit[0])
                            ctx = ctx.advance_fn(hit[1], b[end - 1])
                            i = end
                            continue

                        if c >= 0x80:
                            if is_xid_start_at(b, i):
                                var ch_len = char_len_or_one(b, i)
                                var end = scan_ident_from(b, i + ch_len)
                                var tok = (
                                    TOK_FUNCTION if (ctx.after_fn_kw or is_call_suffix(b, end)) else token_none()
                                )
                                push_run(out, i, end, tok)
                                ctx = ctx.advance(B("a"))
                                i = end
                            else:
                                ctx = ctx.advance(c)
                                i += char_len_or_one(b, i)
                            continue

                        if c == B("(") or c == B(")") or c == B("[") or c == B("]") or c == B("{") or c == B("}"):
                            push_run(out, i, i + 1, TOK_PUNCT_BRACKET)
                            ctx = ctx.advance(c)
                            i += 1
                        elif c == B("."):
                            if get_is(b, i + 1, B(".")):
                                var end = i + 2
                                while get_is(b, end, B(".")):
                                    end += 1
                                if get_is(b, end, B("=")):
                                    end += 1
                                push_run(out, i, end, TOK_OPERATOR)
                                ctx = ctx.advance(b[end - 1])
                                i = end
                            else:
                                push_run(out, i, i + 1, TOK_PUNCT_DELIMITER)
                                ctx = ctx.advance_dot()
                                i += 1
                        elif c == B(":"):
                            if get_is(b, i + 1, B("=")):
                                push_run(out, i, i + 2, TOK_OPERATOR)
                                ctx = ctx.advance(B("="))
                                i += 2
                            elif get_is(b, i + 1, B(":")):
                                push_run(out, i, i + 2, TOK_PUNCT_DELIMITER)
                                ctx = ctx.advance(B(":"))
                                i += 2
                            else:
                                push_run(out, i, i + 1, TOK_PUNCT_DELIMITER)
                                ctx = ctx.advance(B(":"))
                                i += 1
                        elif c == B(",") or c == B(";"):
                            push_run(out, i, i + 1, TOK_PUNCT_DELIMITER)
                            ctx = ctx.advance(c)
                            i += 1
                        elif (
                            c == B("+")
                            or c == B("-")
                            or c == B("*")
                            or c == B("/")
                            or c == B("%")
                            or c == B("=")
                            or c == B("!")
                            or c == B("<")
                            or c == B(">")
                            or c == B("&")
                            or c == B("|")
                            or c == B("^")
                            or c == B("~")
                            or c == B("?")
                            or c == B("\\")
                        ):
                            push_run(out, i, i + 1, TOK_OPERATOR)
                            ctx = ctx.advance(c)
                            i += 1
                        else:
                            ctx = ctx.advance(c)
                            i += 1
            case ScanState.SingleLineDoubleQuote():
                var r = scan_double_quote(b, i, i, start_byte, step_max, out)
                i = r[0]
                state = r[1]
                if is_line_normal(state):
                    ctx = ctx.advance(B('"'))
            case ScanState.SingleLineSingleQuote(close):
                var r = scan_single_quote(b, i, i, close, start_byte, step_max, out)
                i = r[0]
                state = r[1]
                if is_line_normal(state):
                    ctx = ctx.advance(B("'"))
            case ScanState.SingleLineSingleQuoteProbe(probe):
                var r = resume_single_quote_probe(b, i, probe, ctx, probe_limit, probe_bytes, out)
                i = r[0]
                state = r[1]
                if is_line_normal(state) and i > 0:
                    ctx = ctx.advance(b[i - 1])
            case ScanState.SingleLineLabel(end_in):
                var end = floor_or_ceil_char_boundary(b, min(end_in, n))
                if i >= end:
                    state = scan_normal()
                    continue
                var stop = end
                if step_max != NO_LIMIT and end - start_byte > step_max:
                    stop = min(floor_or_ceil_char_boundary(b, max(start_byte + step_max, i + 1)), end)
                push_run(out, i, stop, TOK_LABEL)
                i = stop
                if i >= end:
                    ctx = ctx.advance(b[i - 1])
                    state = scan_normal()
            case ScanState.SingleLineComment(doc):
                var tok = TOK_COMMENT_DOC if doc else TOK_COMMENT
                var end = n
                if step_max != NO_LIMIT and n - start_byte > step_max:
                    end = floor_or_ceil_char_boundary(b, max(start_byte + step_max, i + 1))
                push_run(out, i, end, tok)
                i = end
                if i >= n:
                    state = scan_normal()

    return (i, state, ctx)


def highlight_auto(imm src: List[UInt8]) -> List[AutoRun]:
    """Lang::AUTO tokens of the UTF-8 source `src`: runs in order, absolute byte offsets, no `NONE` runs."""
    var out = List[AutoRun]()
    if len(src) == 0:
        return out^
    var kt = build_keyword_table()
    var state = LineState.Normal()
    var line_start = 0
    while True:
        var span = next_line_span(src, line_start)
        var line_end = span[0]
        var next_start = span[1]
        var ending = span[2]
        var line = bytes_of(src, line_start, line_end)
        var line_runs = List[AutoRun]()
        var r = lex_line_slice(
            line, 0, ScanState.Line(state), LexCtx(), NO_LIMIT, line_runs, kt
        )
        state = finish_line(r[1])
        for k in range(len(line_runs)):
            var run = line_runs[k]
            out.append(AutoRun(line_start + run.start, line_start + run.end, run.token))
        if is_no_ending(ending):
            break
        line_start = next_start
    return out^


def is_no_ending(e: LineEnding) -> Bool:
    match e:
        case LineEnding.NoEnding:
            return True
        case _:
            return False


def is_plain_tag(name: List[UInt8]) -> Bool:
    """Whether `name` (ASCII case ignored) is one of the plain-text tags (`plain`, `log`, `txt`, ...)."""
    var lower = List[UInt8]()
    for c in name:
        var x = c
        if x >= 65 and x <= 90:
            x += 32
        lower.append(x)
    return build_keyword_table().find(plain_tags(), lower, 0, len(lower)) >= 0
