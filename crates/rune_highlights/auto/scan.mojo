# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Token-family scanners for Lang::AUTO: comments, identifiers, numbers, attributes, keywords.

The Rust SWAR word scans are plain byte loops here (same first-match results, no speed work).
"""

from rune_highlights.token import Token, token_none
from rune_highlights.auto.types import (
    AutoRun,
    BlockDepth,
    LexCtx,
    LineState,
    NO_LIMIT,
    ScanState,
    TOK_COMMENT,
    TOK_COMMENT_DOC,
    TOK_CONSTANT,
    TOK_CONSTANT_BUILTIN,
    TOK_FUNCTION,
    TOK_KEYWORD,
    TOK_KEYWORD_CONTROL,
    TOK_TYPE,
)
from rune_highlights.auto.chars import (
    B,
    bytes_eq_lit,
    bytes_of,
    char_len_or_one,
    char_literal_end_at,
    decode_char,
    is_ascii_digit,
    is_ascii_hexdigit,
    is_ascii_ident_continue,
    is_ascii_ident_start,
    is_ascii_lower,
    is_ascii_upper,
    is_char_boundary,
    is_word_char_before,
    is_xid_continue_at,
    is_xid_start_at,
    push_run,
)
from rune_highlights.auto.keywords import (
    KeywordTable,
    builtin_constants,
    builtin_types,
    control_keywords,
    keywords,
    preproc_directives,
)
from rune_unicode.lib import is_xid_continue, is_xid_start


def find_either_byte(b: List[UInt8], start: Int, a: UInt8, bb: UInt8) -> Int:
    """First index `>= start` holding `a` or `bb`, or `len(b)`."""
    var i = start
    while i < len(b):
        if b[i] == a or b[i] == bb:
            return i
        i += 1
    return len(b)


def skip_ascii_except2_bounded(
    b: List[UInt8], i: Int, budget_origin: Int, max_bytes: Int, a: UInt8, bb: UInt8
) -> Int:
    """Advances past `b[i]` (ASCII) and following bytes that are ASCII and not `a` or `bb`,
    stopping at the budget (`max_bytes`, relative to `budget_origin`) or at `a`, `bb` or a non-ASCII byte."""
    var end = len(b)
    if max_bytes != NO_LIMIT:
        end = min(max(budget_origin + max_bytes, i + 1), len(b))
    var j = i + 1
    while j < end:
        var x = b[j]
        if x >= 0x80 or x == a or x == bb:
            return j
        j += 1
    return end


def ident_tail_end(b: List[UInt8], from_i: Int) -> Int:
    """First index `>= from_i` that is not an ASCII identifier continuation byte."""
    var j = from_i
    while j < len(b) and is_ascii_ident_continue(b[j]):
        j += 1
    return j


def scan_ident_from(b: List[UInt8], start: Int) -> Int:
    var i = start
    while i < len(b):
        var c = b[i]
        if is_ascii_ident_continue(c):
            i = ident_tail_end(b, i + 1)
        elif c >= 0x80:
            if is_xid_continue_at(b, i):
                i += char_len_or_one(b, i)
            else:
                break
        else:
            break
    return i


def scan_ascii_or_unicode_ident(b: List[UInt8], start: Int) -> Int:
    var i = ident_tail_end(b, start + 1)
    if i < len(b) and b[i] >= 0x80:
        return scan_ident_from(b, i)
    return i


def scan_strict_ident(b: List[UInt8], start: Int) -> Int:
    if start >= len(b):
        return start
    var c = b[start]
    if is_ascii_ident_start(c):
        return scan_ascii_or_unicode_ident(b, start)
    if c >= 0x80:
        if is_xid_start_at(b, start):
            return scan_ident_from(b, start + char_len_or_one(b, start))
        return start
    return start


def scan_block_comment(
    b: List[UInt8],
    start_i: Int,
    budget_origin: Int,
    depth_in: UInt8,
    doc: Bool,
    max_bytes: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var i = start_i
    var depth = depth_in
    var n = len(b)
    var tok = TOK_COMMENT_DOC if doc else TOK_COMMENT
    var seg_start = i
    while i < n:
        if max_bytes != NO_LIMIT and i > budget_origin and i - budget_origin >= max_bytes and is_char_boundary(b, i):
            push_run(out, seg_start, i, tok)
            return (i, ScanState.Line(LineState.BlockComment(BlockDepth(depth, doc))))
        if b[i] == B("/") and i + 1 < n and b[i + 1] == B("*"):
            if depth < 255:
                depth += 1
            i += 2
        elif b[i] == B("*") and i + 1 < n and b[i + 1] == B("/"):
            i += 2
            if depth == 1:
                push_run(out, seg_start, i, tok)
                return (i, ScanState.Line(LineState.Normal()))
            depth -= 1
        elif b[i] < 0x80:
            i = skip_ascii_except2_bounded(b, i, budget_origin, max_bytes, B("/"), B("*"))
        else:
            i += char_len_or_one(b, i)
    push_run(out, seg_start, n, tok)
    return (n, ScanState.Line(LineState.BlockComment(BlockDepth(depth, doc))))


comptime MAX_ATTR_SCAN = 512
comptime MAX_ATTR_DEPTH = 8


def can_start_raw_string(b: List[UInt8], r_at: Int) -> Bool:
    if not is_word_char_before(b, r_at):
        return True
    var prev = b[r_at - 1]
    return (prev == B("b") or prev == B("c")) and not is_word_char_before(b, r_at - 1)


def scan_attr_raw_string(b: List[UInt8], r_at: Int, limit: Int) -> Int:
    """End of a raw string at `r_at` (the `r`) inside an attribute, `limit` when unterminated, or `-1` when not a raw string."""
    var hashes = 0
    while hashes <= 255 and r_at + 1 + hashes < limit and b[r_at + 1 + hashes] == B("#"):
        hashes += 1
    if hashes > 255 or r_at + 1 + hashes >= limit or b[r_at + 1 + hashes] != B('"'):
        return -1
    var k = r_at + 2 + hashes
    while k < limit:
        if b[k] == B('"'):
            var got = 0
            while got < hashes and k + 1 + got < limit and b[k + 1 + got] == B("#"):
                got += 1
            if got == hashes:
                return k + 1 + hashes
            k += 1 + got
        else:
            k += 1
    return limit


def try_hash_attribute(b: List[UInt8], i: Int, mut ctx: LexCtx) -> Int:
    """End of a `#[...]` / `#![...]` attribute starting at `i`, or `-1`."""
    var n = len(b)
    var bracket_at: Int
    if i + 1 < n and b[i + 1] == B("["):
        bracket_at = i + 1
    elif i + 2 < n and b[i + 1] == B("!") and b[i + 2] == B("["):
        bracket_at = i + 2
    else:
        return -1
    var limit = min(n, i + MAX_ATTR_SCAN)
    var probe_start = max(ctx.no_close_bracket_before, bracket_at + 1)
    var probe = probe_start
    while probe < limit and b[probe] != B("]"):
        probe += 1
    ctx.no_close_bracket_before = max(ctx.no_close_bracket_before, probe)
    if ctx.no_close_bracket_before < limit:
        var depth = 1
        var j = bracket_at + 1
        var in_str = False
        while j < limit:
            var c = b[j]
            if in_str:
                if c == B("\\"):
                    j = min(j + 2, limit)
                    continue
                if c == B('"'):
                    in_str = False
            else:
                if c == B('"'):
                    in_str = True
                elif c == B("/") and j + 1 < limit and b[j + 1] == B("/"):
                    break
                elif c == B("/") and j + 1 < limit and b[j + 1] == B("*"):
                    var cdepth = 1
                    j += 2
                    while j + 1 < limit and cdepth > 0:
                        if b[j] == B("/") and b[j + 1] == B("*"):
                            cdepth += 1
                            j += 2
                        elif b[j] == B("*") and b[j + 1] == B("/"):
                            cdepth -= 1
                            j += 2
                        else:
                            j += 1
                    if cdepth > 0:
                        break
                    continue
                elif c == B("'"):
                    var lit_end = char_literal_end_at(b, j)
                    if lit_end >= 0 and lit_end <= limit:
                        j = lit_end
                        continue
                elif c == B("r") and can_start_raw_string(b, j):
                    var raw_end = scan_attr_raw_string(b, j, limit)
                    if raw_end >= 0:
                        j = raw_end
                        continue
                elif c == B("#") and j + 1 < n and b[j + 1] == B("["):
                    break
                elif c == B("["):
                    depth += 1
                    if depth > MAX_ATTR_DEPTH:
                        break
                elif c == B("]"):
                    depth -= 1
                    if depth == 0:
                        return j + 1
            j += 1
    var ident_limit = min(n, bracket_at + 1 + MAX_ATTR_SCAN)
    var end = bracket_at + 1
    while end < ident_limit and (is_ascii_ident_continue(b[end]) or b[end] == B(":")):
        end += 1
    return end


def try_hex_color(b: List[UInt8], i: Int) -> Int:
    """End of a `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa` colour at `i`, or `-1`."""
    var j = i + 1
    while j < len(b) and is_ascii_hexdigit(b[j]):
        j += 1
    var n = j - (i + 1)
    if not (n == 3 or n == 4 or n == 6 or n == 8):
        return -1
    if j < len(b) and is_ascii_ident_continue(b[j]):
        return -1
    return j


def try_hash_directive(b: List[UInt8], i: Int, kt: KeywordTable) -> Tuple[Int, Bool]:
    """`(end, is_odin_attr)` for a `#directive` at `i`; `end` is `-1` when there is none."""
    var start = i + 1
    var n = len(b)
    if not (start < n and (is_ascii_lower(b[start]) or b[start] == B("_"))):
        return (-1, False)
    var end = start + 1
    while end < n and (is_ascii_lower(b[end]) or is_ascii_digit(b[end]) or b[end] == B("_")):
        end += 1
    if end < n and is_ascii_ident_continue(b[end]):
        return (-1, False)
    if kt.find(preproc_directives(), b, start, end) < 0:
        return (-1, False)
    var is_odin = (
        bytes_eq_lit(b, start, end, "align")
        or bytes_eq_lit(b, start, end, "assert")
        or bytes_eq_lit(b, start, end, "bounds_check")
        or bytes_eq_lit(b, start, end, "caller_location")
        or bytes_eq_lit(b, start, end, "config")
        or bytes_eq_lit(b, start, end, "force_inline")
        or bytes_eq_lit(b, start, end, "force_no_inline")
        or bytes_eq_lit(b, start, end, "load")
        or bytes_eq_lit(b, start, end, "location")
        or bytes_eq_lit(b, start, end, "no_bounds_check")
        or bytes_eq_lit(b, start, end, "optional_ok")
        or bytes_eq_lit(b, start, end, "packed")
        or bytes_eq_lit(b, start, end, "partial")
        or bytes_eq_lit(b, start, end, "raw_union")
        or bytes_eq_lit(b, start, end, "shared_nil")
        or bytes_eq_lit(b, start, end, "simd")
        or bytes_eq_lit(b, start, end, "soa")
        or bytes_eq_lit(b, start, end, "type")
    )
    return (end, is_odin)


def consume_exponent(b: List[UInt8], exp_at: Int) -> Int:
    var k = exp_at + 1
    if k < len(b) and (b[k] == B("+") or b[k] == B("-")):
        k += 1
    if not (k < len(b) and is_ascii_digit(b[k])):
        return exp_at
    while k < len(b) and (is_ascii_digit(b[k]) or b[k] == B("_")):
        k += 1
    return k


def consume_number_suffix(b: List[UInt8], start: Int) -> Int:
    var j = start
    if j < len(b) and is_ascii_ident_start(b[j]):
        j += 1
        while j < len(b) and is_ascii_ident_continue(b[j]):
            j += 1
    return j


def scan_number(b: List[UInt8], start: Int) -> Int:
    var n = len(b)
    var j = start
    if b[start] == B("0") and start + 1 < n:
        var prefix = b[start + 1]
        if prefix == B("x") or prefix == B("X"):
            j = start + 2
            while j < n and (is_ascii_hexdigit(b[j]) or b[j] == B("_")):
                j += 1
            if j < n and b[j] == B(".") and j + 1 < n and is_ascii_hexdigit(b[j + 1]):
                j += 1
                while j < n and (is_ascii_hexdigit(b[j]) or b[j] == B("_")):
                    j += 1
            if j < n and (b[j] == B("p") or b[j] == B("P")):
                j = consume_exponent(b, j)
            return consume_number_suffix(b, j)
        if prefix == B("b") or prefix == B("B"):
            j = start + 2
            while j < n and (b[j] == B("0") or b[j] == B("1") or b[j] == B("_")):
                j += 1
            return consume_number_suffix(b, j)
        if prefix == B("o") or prefix == B("O"):
            j = start + 2
            while j < n and ((b[j] >= B("0") and b[j] <= B("7")) or b[j] == B("_")):
                j += 1
            return consume_number_suffix(b, j)
    while j < n and (is_ascii_digit(b[j]) or b[j] == B("_")):
        j += 1
    if j < n and b[j] == B(".") and j + 1 < n and is_ascii_digit(b[j + 1]):
        j += 1
        while j < n and (is_ascii_digit(b[j]) or b[j] == B("_")):
            j += 1
    if j < n and (b[j] == B("e") or b[j] == B("E")):
        j = consume_exponent(b, j)
    return consume_number_suffix(b, j)


def is_call_suffix(b: List[UInt8], end: Int) -> Bool:
    if end >= len(b):
        return False
    var c = b[end]
    if c == B("("):
        return True
    if c == B(":"):
        return end + 2 < len(b) and b[end + 1] == B(":") and b[end + 2] == B("<")
    if c == B("!"):
        if end + 1 >= len(b):
            return False
        var d = b[end + 1]
        return d == B("(") or d == B("[") or d == B("{") or d == B("<")
    return False


def classify_ident_case(wb: List[UInt8]) -> Token:
    """`SCREAMING_SNAKE` constants and `PascalCase` types; `Token.NONE` for neither."""
    if len(wb) < 2:
        return token_none()
    var first_upper = is_ascii_upper(wb[0])
    if not first_upper and wb[0] != B("_"):
        return token_none()
    var has_upper = first_upper
    var has_lower = False
    var all_const = True
    for k in range(1, len(wb)):
        var c = wb[k]
        if is_ascii_upper(c):
            has_upper = True
        elif is_ascii_lower(c):
            has_lower = True
            all_const = False
        elif not is_ascii_digit(c) and c != B("_"):
            all_const = False
    if all_const and has_upper:
        return TOK_CONSTANT
    if first_upper and has_lower:
        return TOK_TYPE
    return token_none()


def is_fn_def_word(wb: List[UInt8]) -> Bool:
    return (
        bytes_eq_lit_all(wb, "def")
        or bytes_eq_lit_all(wb, "fn")
        or bytes_eq_lit_all(wb, "fun")
        or bytes_eq_lit_all(wb, "func")
        or bytes_eq_lit_all(wb, "function")
        or bytes_eq_lit_all(wb, "macro")
        or bytes_eq_lit_all(wb, "proc")
        or bytes_eq_lit_all(wb, "sub")
    )


def bytes_eq_lit_all(wb: List[UInt8], lit: StringLiteral) -> Bool:
    return bytes_eq_lit(wb, 0, len(wb), lit)


def lookup_keyword(kt: KeywordTable, wb: List[UInt8]) -> Tuple[Token, Bool]:
    """Exact keyword lookup: `(token, sets_fn_kw)`; `Token.NONE` when `wb` is no keyword."""
    var n = len(wb)
    if n < 2 or n > 11:
        return (token_none(), False)
    if kt.find(control_keywords(), wb, 0, n) >= 0:
        return (TOK_KEYWORD_CONTROL, False)
    if kt.find(builtin_constants(), wb, 0, n) >= 0:
        return (TOK_CONSTANT_BUILTIN, False)
    if kt.find(keywords(), wb, 0, n) >= 0:
        return (TOK_KEYWORD, is_fn_def_word(wb))
    if kt.find(builtin_types(), wb, 0, n) >= 0:
        return (TOK_TYPE, False)
    return (token_none(), False)


def classify_ident(
    wb: List[UInt8], line_b: List[UInt8], end: Int, ctx: LexCtx, kt: KeywordTable
) -> Tuple[Token, Bool]:
    """Token for the identifier `wb` ending at `end` in its line, and whether it sets `after_fn_kw`."""
    if ctx.after_dot:
        if bytes_eq_lit_all(wb, "await"):
            return (TOK_KEYWORD_CONTROL, False)
        if is_call_suffix(line_b, end):
            return (TOK_FUNCTION, False)
        var c = classify_ident_case(wb)
        if c != token_none():
            return (c, False)
        return (token_none(), False)
    var hit = lookup_keyword(kt, wb)
    if hit[0] != token_none():
        return hit
    var c = classify_ident_case(wb)
    if c != token_none():
        return (c, False)
    if ctx.after_fn_kw or is_call_suffix(line_b, end):
        return (TOK_FUNCTION, False)
    return (token_none(), False)
