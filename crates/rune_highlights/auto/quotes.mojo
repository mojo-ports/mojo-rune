# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/auto/quotes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""String, raw-string, character-literal, lifetime and label scanners for Lang::AUTO.

`ProbeCtx` (Rust's struct of the same name) owns the probe state while a single-quote lookahead
runs; the top-level functions copy its `ctx` and `probed` back to the caller.
"""

from rune_unicode.lib import is_xid_continue, is_xid_start
from rune_highlights.token import Token, token_none
from rune_highlights.auto.types import (
    AutoRun,
    CharTailMode,
    CharTailProbe,
    CloseProbe,
    LexCtx,
    LineState,
    NO_BLOCKER,
    NO_LIMIT,
    ScanState,
    SingleQuoteProbe,
    TOK_LABEL,
    TOK_STRING,
    TOK_STRING_ESCAPE,
)
from rune_highlights.auto.chars import (
    B,
    char_len_or_one,
    char_literal_end_at,
    decode_char,
    fits_u32,
    floor_or_ceil_char_boundary,
    is_ascii_hexdigit,
    is_ascii_ident_continue,
    is_ascii_ident_start,
    is_ascii_whitespace,
    is_char_boundary,
    is_word_char_at,
    is_word_char_before,
    pack_blocker,
    push_run,
    scan_escape,
)
from rune_highlights.auto.scan import find_either_byte, skip_ascii_except2_bounded


def delim_stop_quote(delim: LineState) -> UInt8:
    match delim:
        case LineState.TripleDoubleQuote():
            return B('"')
        case LineState.TripleSingleQuote():
            return B("'")
        case LineState.BacktickString():
            return B("`")
        case _:
            return B("\\")


def scan_multiline_string(
    b: List[UInt8],
    start_i: Int,
    budget_origin: Int,
    delim: LineState,
    max_bytes: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var n = len(b)
    var i = start_i
    var stop_quote = delim_stop_quote(delim)
    var seg_start = i
    while i < n:
        if max_bytes != NO_LIMIT and i > budget_origin and i - budget_origin >= max_bytes and is_char_boundary(b, i):
            push_run(out, seg_start, i, TOK_STRING)
            return (i, ScanState.Line(delim))
        if b[i] == B("\\"):
            push_run(out, seg_start, i, TOK_STRING)
            var esc_end = scan_escape(b, i)
            push_run(out, i, esc_end, TOK_STRING_ESCAPE)
            i = esc_end
            seg_start = i
            continue
        var close_len = 0
        match delim:
            case LineState.TripleDoubleQuote():
                if i + 2 < n and b[i] == B('"') and b[i + 1] == B('"') and b[i + 2] == B('"'):
                    close_len = 3
            case LineState.TripleSingleQuote():
                if i + 2 < n and b[i] == B("'") and b[i + 1] == B("'") and b[i + 2] == B("'"):
                    close_len = 3
            case LineState.BacktickString():
                if b[i] == B("`"):
                    close_len = 1
            case _:
                close_len = 0
        if close_len > 0:
            i += close_len
            push_run(out, seg_start, i, TOK_STRING)
            return (i, ScanState.Line(LineState.Normal()))
        if b[i] < 0x80:
            i = skip_ascii_except2_bounded(b, i, budget_origin, max_bytes, B("\\"), stop_quote)
        else:
            i += char_len_or_one(b, i)
    push_run(out, seg_start, n, TOK_STRING)
    return (n, ScanState.Line(delim))


def scan_raw_double_quote(
    b: List[UInt8],
    start_i: Int,
    budget_origin: Int,
    hashes: UInt8,
    max_bytes: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var n = len(b)
    var i = start_i
    var need = Int(hashes)
    var seg_start = i
    while i < n:
        if max_bytes != NO_LIMIT and i > budget_origin and i - budget_origin >= max_bytes and is_char_boundary(b, i):
            push_run(out, seg_start, i, TOK_STRING)
            return (i, ScanState.Line(LineState.RawDoubleQuote(hashes)))
        if b[i] == B('"'):
            var got = 0
            while got < need and i + 1 + got < n and b[i + 1 + got] == B("#"):
                got += 1
            if got == need:
                i += 1 + need
                push_run(out, seg_start, i, TOK_STRING)
                return (i, ScanState.Line(LineState.Normal()))
            i += 1 + got
        elif b[i] < 0x80:
            i += 1
        else:
            i += char_len_or_one(b, i)
    push_run(out, seg_start, n, TOK_STRING)
    return (n, ScanState.Line(LineState.RawDoubleQuote(hashes)))


def scan_double_quote(
    b: List[UInt8],
    start_seg: Int,
    start_i: Int,
    budget_origin: Int,
    max_bytes: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var n = len(b)
    var seg_start = start_seg
    var i = start_i
    while i < n:
        if max_bytes != NO_LIMIT and i > budget_origin and i - budget_origin >= max_bytes and is_char_boundary(b, i):
            push_run(out, seg_start, i, TOK_STRING)
            return (i, ScanState.SingleLineDoubleQuote())
        var c = b[i]
        if c == B("\\"):
            push_run(out, seg_start, i, TOK_STRING)
            var esc_end = scan_escape(b, i)
            push_run(out, i, esc_end, TOK_STRING_ESCAPE)
            i = esc_end
            seg_start = i
        elif c == B('"'):
            i += 1
            push_run(out, seg_start, i, TOK_STRING)
            return (i, ScanState.Line(LineState.Normal()))
        elif c < 0x80:
            i = skip_ascii_except2_bounded(b, i, budget_origin, max_bytes, B('"'), B("\\"))
        else:
            i += char_len_or_one(b, i)
    push_run(out, seg_start, n, TOK_STRING)
    return (n, ScanState.Line(LineState.Normal()))


def scan_single_quote(
    b: List[UInt8],
    start_seg: Int,
    start_i: Int,
    close: Int,
    budget_origin: Int,
    max_bytes: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var n = len(b)
    var seg_start = start_seg
    var i = start_i
    var end = min(close, n)
    while i < end:
        if (
            max_bytes != NO_LIMIT
            and i > budget_origin
            and i - budget_origin >= max_bytes
            and is_char_boundary(b, i)
            and fits_u32(end)
        ):
            push_run(out, seg_start, i, TOK_STRING)
            return (i, ScanState.SingleLineSingleQuote(end))
        if b[i] == B("\\"):
            push_run(out, seg_start, i, TOK_STRING)
            var esc_end = min(scan_escape(b, i), end)
            push_run(out, i, esc_end, TOK_STRING_ESCAPE)
            i = esc_end
            seg_start = i
        elif b[i] < 0x80:
            i += 1
        else:
            i += char_len_or_one(b, i)
    var finish = close + 1 if close < n else n
    push_run(out, seg_start, finish, TOK_STRING)
    return (finish, ScanState.Line(LineState.Normal()))


def ident_start_end_at(b: List[UInt8], idx: Int) -> Int:
    """End of an identifier-start character at `idx`, or `-1`."""
    if idx >= len(b):
        return -1
    var c = b[idx]
    if c < 0x80:
        return idx + 1 if is_ascii_ident_start(c) else -1
    if is_xid_start(decode_char(b, idx)):
        return idx + char_len_or_one(b, idx)
    return -1


def char_literal_tail_start(b: List[UInt8], at: Int) -> Int:
    var lit_end = char_literal_end_at(b, at)
    if lit_end < 0:
        return -1
    if is_word_char_before(b, at):
        var standalone_b = b[at - 1] == B("b") and not is_word_char_before(b, at - 1)
        if not standalone_b:
            return -1
    if is_word_char_at(b, lit_end):
        return -1
    if lit_end < len(b) and (b[lit_end] == B("'") or b[lit_end] == B("\\")):
        return -1
    return lit_end


def scan_ident_step(b: List[UInt8], start_j: Int, max_scan: Int, mut probed: Int) -> Tuple[Int, Bool]:
    var n = len(b)
    var j = start_j
    var start = start_j
    while j < n:
        if max_scan != NO_LIMIT and j > start and j - start >= max_scan and j < NO_BLOCKER:
            probed += j - start
            return (j, False)
        var c = b[j]
        if is_ascii_ident_continue(c):
            j += 1
        elif c >= 0x80:
            if is_xid_continue(decode_char(b, j)):
                j += char_len_or_one(b, j)
            else:
                break
        else:
            break
    probed += j - start
    return (j, True)


comptime CLOSE_NO = 0
comptime CLOSE_FOUND = 1
comptime CLOSE_PENDING = 2


def scan_close_step(
    b: List[UInt8], start_j: Int, mut last_blocker: Int, max_scan: Int, mut probed: Int
) -> Tuple[Int, Int]:
    """`(kind, value)`: `(CLOSE_NO, 0)` for no closing quote, `(CLOSE_FOUND, close)`, or
    `(CLOSE_PENDING, next_probe)` when the scan budget ran out first."""
    var n = len(b)
    var j = start_j
    var start = start_j
    while j < n:
        if max_scan != NO_LIMIT and j > start and j - start >= max_scan and j < NO_BLOCKER:
            probed += j - start
            return (CLOSE_PENDING, j)
        var c = b[j]
        if c == B("\\"):
            j = scan_escape(b, j)
            continue
        if c == B("'"):
            probed += j - start
            return (CLOSE_FOUND, j)
        var preceded_by_ws = j > 0 and is_ascii_whitespace(b[j - 1])
        var next_c = b[j + 1] if j + 1 < n else UInt8(0)
        var has_next = j + 1 < n
        var is_blocker = False
        if c == B('"') or c == B("`") or c == B("{") or c == B("}") or c == B(";"):
            is_blocker = True
        elif c == B("/"):
            is_blocker = (has_next and next_c == B("*")) or (preceded_by_ws and has_next and next_c == B("/"))
        elif c == B("-"):
            is_blocker = preceded_by_ws and has_next and next_c == B("-")
        elif c == B("#"):
            is_blocker = preceded_by_ws
        if is_blocker:
            last_blocker = j
        j += 1
    probed += j - start
    return (CLOSE_NO, 0)


def scan_char_tail_step(
    b: List[UInt8], start_j: Int, start_mode: CharTailMode, max_scan: Int, mut probed: Int
) -> Tuple[Bool, Bool, Int, CharTailMode]:
    """`(is_pending, value, next_probe, next_mode)`: `value` is the Ok result when not pending."""
    var n = len(b)
    var j = start_j
    var start = start_j
    var mode = start_mode
    while j < n:
        if max_scan != NO_LIMIT and j > start and j - start >= max_scan and j < NO_BLOCKER:
            probed += j - start
            return (True, False, j, mode)
        var c = b[j]
        if mode == CharTailMode.Normal:
            if c == B("/") and j + 1 < n and (b[j + 1] == B("/") or b[j + 1] == B("*")):
                probed += j - start
                return (False, True, 0, mode)
            elif c == B('"'):
                mode = CharTailMode.DoubleQuote
                j += 1
            elif c == B("\\"):
                j = scan_escape(b, j)
            elif c == B("'"):
                if ident_start_end_at(b, j + 1) >= 0:
                    probed += j - start
                    return (False, True, 0, mode)
                mode = CharTailMode.FindQuote
                j += 1
            else:
                j += 1
        elif mode == CharTailMode.DoubleQuote:
            if c == B("\\"):
                j = scan_escape(b, j)
            elif c == B('"'):
                mode = CharTailMode.Normal
                j += 1
            else:
                j += 1
        else:
            if c == B("\\"):
                j = scan_escape(b, j)
            elif c == B("'"):
                probed += j - start
                return (False, True, 0, mode)
            else:
                j += 1
    probed += j - start
    return (False, mode != CharTailMode.FindQuote, 0, mode)


struct ProbeCtx(Movable):
    """The state of one single-quote lookahead: the opening quote, the `LexCtx`, the probe budget
    (`max_probe`, `NO_LIMIT` for none) and the probe count, as the Rust `ProbeCtx` holds them."""

    var open: Int
    var ctx: LexCtx
    var max_probe: Int
    var entry_probed: Int
    var probed: Int

    def __init__(out self, open: Int, ctx: LexCtx, max_probe: Int, probed: Int):
        self.open = open
        self.ctx = ctx
        self.max_probe = max_probe
        self.entry_probed = probed
        self.probed = probed

    def rem(self) -> Int:
        if self.max_probe == NO_LIMIT:
            return NO_LIMIT
        return max(self.max_probe - self.probed, 0)

    def exhausted(self) -> Bool:
        return self.max_probe != NO_LIMIT and self.probed >= self.max_probe and self.probed > self.entry_probed

    def fits(self, nbytes: Int) -> Bool:
        var r = self.rem()
        return r == NO_LIMIT or nbytes <= r

    def emit_or_start_label(mut self, mut out: List[AutoRun], ident_end: Int) -> Tuple[Int, ScanState]:
        var open = self.open
        if self.fits(ident_end - open) or ident_end - open <= 1:
            push_run(out, open, ident_end, TOK_LABEL)
            return (ident_end, ScanState.Line(LineState.Normal()))
        if fits_u32(ident_end):
            push_run(out, open, open + 1, TOK_LABEL)
            return (open + 1, ScanState.SingleLineLabel(ident_end))
        push_run(out, open, ident_end, TOK_LABEL)
        return (ident_end, ScanState.Line(LineState.Normal()))

    def start_string(mut self, imm b: List[UInt8], mut out: List[AutoRun], close: Int) -> Tuple[Int, ScanState]:
        var open = self.open
        if fits_u32(close):
            push_run(out, open, open + 1, TOK_STRING)
            return (open + 1, ScanState.SingleLineSingleQuote(close))
        return scan_single_quote(b, open, open + 1, close, open, NO_LIMIT, out)

    def decide_ident_close(
        mut self,
        imm b: List[UInt8],
        mut out: List[AutoRun],
        ident_end: Int,
        close: Int,
        opens_char: Bool,
        last_blocker: Int,
    ) -> Tuple[Int, ScanState]:
        var next_is_ident = ident_start_end_at(b, close + 1) >= 0
        var has_blocker = last_blocker >= 0 and last_blocker >= ident_end
        if not next_is_ident and not opens_char and not has_blocker:
            return self.start_string(b, out, close)
        return self.emit_or_start_label(out, ident_end)

    def cache_and_decide(
        mut self,
        imm b: List[UInt8],
        mut out: List[AutoRun],
        ident_end: Int,
        close: Int,
        opens_char: Bool,
        last_blocker: Int,
    ) -> Tuple[Int, ScanState]:
        if fits_u32(close) and close < NO_BLOCKER:
            self.ctx.sq_next_close = close
            self.ctx.sq_close_opens_char = opens_char
            self.ctx.sq_last_blocker = pack_blocker(last_blocker)
            self.ctx.sq_blocker_checked = True
        else:
            self.ctx.sq_blocker_checked = False
            self.ctx.sq_last_blocker = NO_BLOCKER
        return self.decide_ident_close(b, out, ident_end, close, opens_char, last_blocker)

    def step_char_tail(
        mut self,
        imm b: List[UInt8],
        mut out: List[AutoRun],
        ident_end: Int,
        close: Int,
        last_blocker: Int,
        probe: Int,
        mode: CharTailMode,
    ) -> Tuple[Int, ScanState]:
        var rem = self.rem()
        var p = self.probed
        var r = scan_char_tail_step(b, probe, mode, rem, p)
        self.probed = p
        if r[0]:
            var st = CharTailProbe(
                ident_end, close, pack_blocker(last_blocker), r[2], r[3]
            )
            return (self.open, ScanState.SingleLineSingleQuoteProbe(SingleQuoteProbe.CharTail(st)))
        return self.cache_and_decide(b, out, ident_end, close, r[1], last_blocker)

    def step_close(
        mut self,
        imm b: List[UInt8],
        mut out: List[AutoRun],
        ident_end: Int,
        probe: Int,
        last_blocker_in: Int,
    ) -> Tuple[Int, ScanState]:
        var rem = self.rem()
        var p = self.probed
        var last_blocker = last_blocker_in
        var r = scan_close_step(b, probe, last_blocker, rem, p)
        self.probed = p
        if r[0] == CLOSE_NO:
            self.ctx.no_sq_close = True
            if ident_end > self.open + 1:
                return self.emit_or_start_label(out, ident_end)
            return (self.open + 1, ScanState.Line(LineState.Normal()))
        if r[0] == CLOSE_PENDING:
            var st = CloseProbe(ident_end, r[1], pack_blocker(last_blocker))
            return (self.open, ScanState.SingleLineSingleQuoteProbe(SingleQuoteProbe.Close(st)))
        var close = r[1]
        var open = self.open
        if ident_end <= open + 1:
            return self.start_string(b, out, close)
        var lit_end = -1
        if ident_start_end_at(b, close + 1) < 0:
            lit_end = char_literal_tail_start(b, close)
        if lit_end < 0:
            return self.cache_and_decide(b, out, ident_end, close, False, last_blocker)
        if self.exhausted() and lit_end < NO_BLOCKER:
            var st = CharTailProbe(ident_end, close, pack_blocker(last_blocker), lit_end, CharTailMode.Normal)
            return (open, ScanState.SingleLineSingleQuoteProbe(SingleQuoteProbe.CharTail(st)))
        return self.step_char_tail(b, out, ident_end, close, last_blocker, lit_end, CharTailMode.Normal)

    def finish_ident(mut self, imm b: List[UInt8], mut out: List[AutoRun], ident_end: Int) -> Tuple[Int, ScanState]:
        var open = self.open
        if ident_end > open + 1:
            if ident_end < len(b) and b[ident_end] == B("'"):
                if self.fits(ident_end + 1 - open):
                    push_run(out, open, ident_end + 1, TOK_STRING)
                    return (ident_end + 1, ScanState.Line(LineState.Normal()))
                return self.start_string(b, out, ident_end)
            var is_label_colon = (
                ident_end < len(b)
                and b[ident_end] == B(":")
                and not (ident_end + 1 < len(b) and b[ident_end + 1] == B(":"))
                and not (ident_end + 2 < len(b) and b[ident_end + 1] == B("/") and b[ident_end + 2] == B("/"))
            )
            var lifetime_prefix = self.ctx.in_lifetime_params or self.ctx.prev_non_ws == B("&") or self.ctx.prev_non_ws == B("<")
            if is_label_colon or lifetime_prefix:
                if self.ctx.prev_non_ws == B("<"):
                    self.ctx.in_lifetime_params = True
                return self.emit_or_start_label(out, ident_end)
            if self.ctx.no_sq_close:
                return self.emit_or_start_label(out, ident_end)
            var cached = self.ctx.sq_next_close
            if cached > open and self.ctx.sq_blocker_checked:
                var opens_char = self.ctx.sq_close_opens_char
                var blocker = self.ctx.sq_last_blocker if self.ctx.sq_last_blocker != NO_BLOCKER else -1
                return self.decide_ident_close(b, out, ident_end, cached, opens_char, blocker)
        elif self.ctx.no_sq_close:
            return (open + 1, ScanState.Line(LineState.Normal()))
        else:
            var cached = self.ctx.sq_next_close
            if cached > open:
                return self.start_string(b, out, cached)
        if self.exhausted() and ident_end < NO_BLOCKER:
            var st = CloseProbe(ident_end, ident_end, NO_BLOCKER)
            return (open, ScanState.SingleLineSingleQuoteProbe(SingleQuoteProbe.Close(st)))
        return self.step_close(b, out, ident_end, ident_end, -1)

    def step_ident(mut self, imm b: List[UInt8], mut out: List[AutoRun], start: Int) -> Tuple[Int, ScanState]:
        var rem = self.rem()
        var p = self.probed
        var r = scan_ident_step(b, start, rem, p)
        self.probed = p
        if not r[1]:
            return (self.open, ScanState.SingleLineSingleQuoteProbe(SingleQuoteProbe.Ident(r[0])))
        return self.finish_ident(b, out, r[0])


def scan_single_quote_or_lifetime(
    b: List[UInt8],
    i: Int,
    mut ctx: LexCtx,
    max_probe: Int,
    mut probed: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var n = len(b)
    if i + 1 < n and b[i + 1] == B("'"):
        push_run(out, i, i + 2, TOK_STRING)
        return (i + 2, ScanState.Line(LineState.Normal()))
    if i + 1 < n and b[i + 1] == B("\\"):
        var esc_end = scan_escape(b, i + 1)
        if esc_end < n and b[esc_end] == B("'"):
            push_run(out, i, i + 1, TOK_STRING)
            push_run(out, i + 1, esc_end, TOK_STRING_ESCAPE)
            push_run(out, esc_end, esc_end + 1, TOK_STRING)
            return (esc_end + 1, ScanState.Line(LineState.Normal()))
    if i + 1 < n:
        var ch = decode_char(b, i + 1)
        if ch != 92 and ch != 39:
            var after_ch = i + 1 + char_len_or_one(b, i + 1)
            if after_ch < n and b[after_ch] == B("'"):
                push_run(out, i, after_ch + 1, TOK_STRING)
                return (after_ch + 1, ScanState.Line(LineState.Normal()))
    var pc = ProbeCtx(i, ctx, max_probe, probed)
    var first_end = ident_start_end_at(b, i + 1)
    var result: Tuple[Int, ScanState]
    if first_end >= 0:
        result = pc.step_ident(b, out, first_end)
    else:
        result = pc.finish_ident(b, out, i + 1)
    ctx = pc.ctx
    probed = pc.probed
    return result


def clamp_int(x: Int, lo: Int, hi: Int) -> Int:
    return max(lo, min(x, hi))


def resume_single_quote_probe(
    b: List[UInt8],
    open: Int,
    probe: SingleQuoteProbe,
    mut ctx: LexCtx,
    max_probe: Int,
    mut probed: Int,
    mut out: List[AutoRun],
) -> Tuple[Int, ScanState]:
    var n = len(b)
    var min_after = min(open + 1, n)
    var pc = ProbeCtx(open, ctx, max_probe, probed)
    var result: Tuple[Int, ScanState]
    match probe:
        case SingleQuoteProbe.Ident(p):
            var start = floor_or_ceil_char_boundary(b, clamp_int(p, min_after, n))
            result = pc.step_ident(b, out, start)
        case SingleQuoteProbe.Close(cp):
            var ident_end = clamp_int(cp.ident_end, min_after, n)
            var pos = clamp_int(cp.probe, ident_end, n)
            var blocker = cp.last_blocker if cp.last_blocker != NO_BLOCKER else -1
            if blocker >= pos:
                blocker = -1
            result = pc.step_close(b, out, ident_end, pos, blocker)
        case SingleQuoteProbe.CharTail(tp):
            var ident_end = clamp_int(tp.ident_end, min_after, n)
            var close = min(tp.close, n)
            if close >= n or b[close] != B("'") or close <= ident_end:
                result = pc.emit_or_start_label(out, ident_end)
            else:
                var pos = clamp_int(tp.probe, close + 1, n)
                var blocker = tp.last_blocker if tp.last_blocker != NO_BLOCKER else -1
                if blocker >= close:
                    blocker = -1
                result = pc.step_char_tail(b, out, ident_end, close, blocker, pos, tp.mode)
    ctx = pc.ctx
    probed = pc.probed
    return result


def try_prefixed_literal(
    b: List[UInt8], i: Int, mut ctx: LexCtx, mut out: List[AutoRun]
) -> Tuple[Bool, Int, ScanState]:
    """`(found, next_i, state)` for a `b"`, `r#"`, `c"`, `f"`, `br"` or `b'` style prefixed literal at `i`."""
    var n = len(b)
    var c0 = b[i]
    var c1 = b[i + 1] if i + 1 < n else UInt8(0)
    var has_c1 = i + 1 < n
    var is_b_or_c_or_f = c0 == B("b") or c0 == B("c") or c0 == B("f")
    var prefix_len: Int
    if is_b_or_c_or_f and has_c1 and c1 == B("r"):
        prefix_len = 2
    elif c0 == B("r") and has_c1 and (c1 == B("b") or c1 == B("f")):
        prefix_len = 2
    elif c0 == B("r") or is_b_or_c_or_f:
        prefix_len = 1
    else:
        return (False, 0, ScanState.Line(LineState.Normal()))
    var p_end = i + prefix_len
    var has_r = c0 == B("r") or (has_c1 and c1 == B("r"))

    if has_r and p_end < n and b[p_end] == B("#"):
        var hashes = 0
        while hashes <= 255 and p_end + hashes < n and b[p_end + hashes] == B("#"):
            hashes += 1
        if hashes <= 255 and p_end + hashes < n and b[p_end + hashes] == B('"'):
            var open_end = p_end + hashes + 1
            push_run(out, i, open_end, TOK_STRING)
            return (True, open_end, ScanState.Line(LineState.RawDoubleQuote(UInt8(hashes))))
        return (False, 0, ScanState.Line(LineState.Normal()))

    if p_end < n and b[p_end] == B('"'):
        if p_end + 2 < n and b[p_end + 1] == B('"') and b[p_end + 2] == B('"'):
            push_run(out, i, p_end + 3, TOK_STRING)
            return (True, p_end + 3, ScanState.Line(LineState.TripleDoubleQuote()))
        elif has_r:
            push_run(out, i, p_end + 1, TOK_STRING)
            return (True, p_end + 1, ScanState.Line(LineState.RawDoubleQuote(0)))
        else:
            push_run(out, i, p_end + 1, TOK_STRING)
            return (True, p_end + 1, ScanState.SingleLineDoubleQuote())
    if (
        p_end < n
        and b[p_end] == B("'")
        and prefix_len == 1
        and c0 == B("b")
        and char_literal_end_at(b, p_end) >= 0
    ):
        push_run(out, i, p_end, TOK_STRING)
        var probed = 0
        var r = scan_single_quote_or_lifetime(b, p_end, ctx, NO_LIMIT, probed, out)
        return (True, r[0], r[1])
    return (False, 0, ScanState.Line(LineState.Normal()))
