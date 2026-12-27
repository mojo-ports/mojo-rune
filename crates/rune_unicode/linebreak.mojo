# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/src/linebreak.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""UAX #14 (Unicode 17.0.0) + CSS Text 3 rule-based line breaking (eager boundary list)."""
from rune_unicode.enums import (
    GeneralCategory as Gc,
    LineBreakClass as Lb,
    AI,
    AL,
    B2,
    BA,
    BB,
    BK,
    CB,
    CL,
    CM,
    CR,
    EX,
    GL,
    HY,
    ID,
    IN,
    IS,
    LF,
    NS,
    NU,
    OP,
    PO,
    PR,
    QU,
    SA,
    SG,
    SP,
    SY,
    ZW,
    NL,
    WJ,
    CP,
    CJ,
    HL,
    RI,
    EB,
    EM,
    AK,
    AP,
    AS,
    VF,
    VI,
    HH,
    XX,
)
from rune_unicode.lookup import lookup
from rune_unicode.tables import LB_PAIR_CELLS
from rune_unicode.tabread import rd
from rune_unicode.grapheme import grapheme_boundaries
from rune_unicode.utf8 import cp_at, utf8_len


comptime ZWJ_LB = Lb.ZWJ
comptime H2 = Lb.H2
comptime H3 = Lb.H3
comptime JL = Lb.JL
comptime JV = Lb.JV
comptime JT = Lb.JT


enum LineBreakStrictness(Copyable, ImplicitlyCopyable, Equatable):
    """CSS Text 3 `line-break` strictness level (default `Strict`)."""

    case Loose
    case Normal
    case Strict
    case Anywhere


enum LineBreakWordOption(Copyable, ImplicitlyCopyable, Equatable):
    """CSS Text 3 `word-break` mode (default `Normal`)."""

    case Normal
    case BreakAll
    case KeepAll


@fieldwise_init
struct LineBreakOptions(Copyable, ImplicitlyCopyable):
    var strictness: LineBreakStrictness
    var word_option: LineBreakWordOption
    var ja_zh: Bool

    @staticmethod
    def default() -> LineBreakOptions:
        return LineBreakOptions(LineBreakStrictness.Strict, LineBreakWordOption.Normal, False)


@fieldwise_init
struct Tok(Copyable, ImplicitlyCopyable):
    var ch: UInt32
    var lb: Lb
    var is_ea: Bool
    var is_pi: Bool
    var is_pf: Bool
    var is_dotted: Bool
    var is_ext_pict_cn: Bool
    var is_keep_all: Bool
    var is_zwj: Bool


def _resolve_tok(ch: UInt32, opts: LineBreakOptions) -> Tok:
    var p = lookup(ch)
    var raw = p.line_break_class()
    var gc = p.general_category()
    var is_mark_sa = gc == Gc.NonspacingMark or gc == Gc.SpacingMark
    var is_keep_all = (
        raw == AI
        or raw == AL
        or raw == ID
        or raw == NU
        or raw == HY
        or raw == H2
        or raw == H3
        or raw == JL
        or raw == JV
        or raw == JT
        or raw == CJ
        or raw == XX
        or raw == SG
        or raw == SA
    ) and not (raw == SA and is_mark_sa)

    var lb = raw
    if raw == AI or raw == SG or raw == XX:
        lb = AL
    elif raw == SA:
        lb = CM if is_mark_sa else AL
    elif raw == CJ:
        if (
            opts.word_option == LineBreakWordOption.BreakAll
            or opts.strictness == LineBreakStrictness.Normal
            or opts.strictness == LineBreakStrictness.Loose
        ):
            lb = ID
        else:
            lb = NS
    if opts.word_option == LineBreakWordOption.BreakAll and (lb == AL or lb == NU):
        lb = ID
    return Tok(
        ch,
        lb,
        p.east_asian_width().is_east_asian(),
        gc == Gc.InitialPunctuation,
        gc == Gc.FinalPunctuation,
        ch == 0x25CC,
        p.is_extended_pictographic() and gc == Gc.Unassigned,
        is_keep_all,
        raw == ZWJ_LB,
    )


def _apply_lb10(mut tok: Tok, break_all: Bool):
    """UAX #14 LB10: treat any remaining (orphan) `CM` or `ZWJ` as plain `AL` (not `$EastAsian`)."""
    if tok.lb == CM or tok.lb == ZWJ_LB:
        tok.lb = ID if break_all else AL
        tok.is_ea = False


def _is_lb9_barrier(lb: Lb) -> Bool:
    return lb == BK or lb == CR or lb == LF or lb == NL or lb == SP or lb == ZW


def _is_aksara_base(t: Tok) -> Bool:
    return t.lb == AK or t.lb == AS or t.is_dotted


def _pair_cell(left: Lb, right: Lb) -> UInt64:
    return rd(LB_PAIR_CELLS.as_bytes(), Int(left.to_u8()) * 49 + Int(right.to_u8()), 1)


enum SpRun(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Zw
    case Op
    case QuPi
    case ClCp
    case B2


enum NuState(Copyable, ImplicitlyCopyable, Equatable):
    case None_
    case Tail
    case Close


def _sp_run_of(lb: Lb, lb15a_qu: Bool) -> SpRun:
    if lb == ZW:
        return SpRun.Zw
    if lb == OP:
        return SpRun.Op
    if lb == CL or lb == CP:
        return SpRun.ClCp
    if lb == B2:
        return SpRun.B2
    if lb == QU and lb15a_qu:
        return SpRun.QuPi
    return SpRun.None_


struct RuleState(Copyable):
    var prev2: Optional[Tok]
    var prev: Tok
    var after_zwj: Bool
    var sp_run: SpRun
    var ri_odd: Bool
    var nu: NuState
    var lb15a_qu: Bool
    var word_init_hy: Bool
    var hl_hy: Bool
    var ak_vi: Bool

    def __init__(out self, first_in: Tok, break_all: Bool):
        """`RuleState::from_first`."""
        var first = first_in
        self.after_zwj = first.is_zwj
        _apply_lb10(first, break_all)
        self.lb15a_qu = first.lb == QU and first.is_pi
        self.sp_run = _sp_run_of(first.lb, self.lb15a_qu)
        self.prev2 = Optional[Tok]()
        self.prev = first
        self.ri_odd = first.lb == RI
        self.nu = NuState.Tail if first.lb == NU else NuState.None_
        self.word_init_hy = first.lb == HY or first.lb == HH
        self.hl_hy = False
        self.ak_vi = False

    def advance_token(mut self, next: Tok, raw_zwj: Bool):
        var prev = self.prev
        var lb15a_qu = (
            next.lb == QU
            and next.is_pi
            and (
                prev.lb == BK
                or prev.lb == CR
                or prev.lb == LF
                or prev.lb == NL
                or prev.lb == OP
                or prev.lb == QU
                or prev.lb == GL
                or prev.lb == SP
                or prev.lb == ZW
            )
        )
        var next_hy = next.lb == HY or next.lb == HH
        var word_init_hy = next_hy and (
            prev.lb == BK
            or prev.lb == CR
            or prev.lb == LF
            or prev.lb == NL
            or prev.lb == SP
            or prev.lb == ZW
            or prev.lb == CB
            or prev.lb == GL
        )
        var hl_hy = next_hy and prev.lb == HL
        var ak_vi = next.lb == VI and _is_aksara_base(prev)
        var nu = NuState.None_
        if next.lb == NU:
            nu = NuState.Tail
        elif self.nu == NuState.Tail and (next.lb == SY or next.lb == IS):
            nu = NuState.Tail
        elif self.nu == NuState.Tail and (next.lb == CL or next.lb == CP):
            nu = NuState.Close
        var sp_run = self.sp_run
        if next.lb != SP:
            sp_run = _sp_run_of(next.lb, lb15a_qu)
        self.ri_odd = next.lb == RI and not self.ri_odd
        self.prev2 = Optional[Tok](prev)
        self.prev = next
        self.after_zwj = raw_zwj
        self.sp_run = sp_run
        self.nu = nu
        self.lb15a_qu = lb15a_qu
        self.word_init_hy = word_init_hy
        self.hl_hy = hl_hy
        self.ak_vi = ak_vi


@fieldwise_init
struct Peek(Copyable, ImplicitlyCopyable):
    var tok: Tok
    var pos: Int


def _peek_after[
    o: ImmOrigin
](b: Span[UInt8, o], from_in: Int, base_lb: Lb, opts: LineBreakOptions) -> Optional[Peek]:
    """Peeks the next post-LB9 non-absorbed token starting at `from_in`."""
    var barrier = _is_lb9_barrier(base_lb)
    var from_pos = from_in
    while from_pos < len(b):
        var ch = cp_at(b, from_pos)
        var next_pos = from_pos + utf8_len(b[from_pos])
        var t = _resolve_tok(ch, opts)
        if not barrier and (t.lb == CM or t.lb == ZWJ_LB):
            from_pos = next_pos
            continue
        _apply_lb10(t, opts.word_option == LineBreakWordOption.BreakAll)
        return Optional[Peek](Peek(t, next_pos))
    return Optional[Peek]()


def _is_tailored_ns(ch: UInt32, opts: LineBreakOptions) -> Bool:
    if opts.strictness == LineBreakStrictness.Normal:
        return opts.ja_zh and (ch == 0x301C or ch == 0x30A0)
    if opts.strictness == LineBreakStrictness.Loose:
        if (
            ch == 0x3005
            or ch == 0x303B
            or ch == 0x309D
            or ch == 0x309E
            or ch == 0x30FD
            or ch == 0x30FE
        ):
            return True
        return opts.ja_zh and (
            ch == 0x301C
            or ch == 0x30A0
            or ch == 0x30FB
            or ch == 0xFF1A
            or ch == 0xFF1B
            or ch == 0xFF65
            or ch == 0x203C
            or (ch >= 0x2047 and ch <= 0x2049)
        )
    return False


def _is_lb15b_follow(t: Optional[Lb]) -> Bool:
    if not t:
        return True
    var lb = t.value()
    return (
        lb == SP
        or lb == GL
        or lb == WJ
        or lb == CL
        or lb == QU
        or lb == CP
        or lb == EX
        or lb == IS
        or lb == SY
        or lb == BK
        or lb == CR
        or lb == LF
        or lb == NL
        or lb == ZW
    )


def _peek_lb[
    o: ImmOrigin
](b: Span[UInt8, o], after: Int, base_lb: Lb, opts: LineBreakOptions) -> Optional[Lb]:
    var p = _peek_after(b, after, base_lb, opts)
    if p:
        return Optional[Lb](p.value().tok.lb)
    return Optional[Lb]()


def _allows_css_tailored_break[
    o: ImmOrigin
](
    st: RuleState,
    right: Tok,
    b: Span[UInt8, o],
    after_right: Int,
    opts: LineBreakOptions,
) -> Bool:
    """`True` when CSS Text 3 `Normal` or `Loose` relaxes a UAX #14 prohibition for
    `(st.prev, right)` and no higher-precedence non-relaxed `LB12..LB22` rule forbids breaking."""
    var left = st.prev
    var l = left.lb
    var r = right.lb
    var loose = opts.strictness == LineBreakStrictness.Loose
    var relax_ns = r == NS and _is_tailored_ns(right.ch, opts)
    var relax_hh = loose and l == ID and (right.ch == 0x2010 or right.ch == 0x2013)
    var relax_in = loose and l == IN and r == IN
    var relax_ex = loose and opts.ja_zh and r == EX and (right.ch == 0xFF01 or right.ch == 0xFF1F)
    var relax_po = (
        loose
        and opts.ja_zh
        and r == PO
        and (
            right.is_ea
            or right.ch == 0x00B0
            or right.ch == 0x2030
            or right.ch == 0x2032
            or right.ch == 0x2033
            or right.ch == 0x2035
            or right.ch == 0x2103
            or right.ch == 0x2109
        )
    )
    var relax_pr = (
        loose
        and opts.ja_zh
        and l == PR
        and (
            left.is_ea
            or left.ch == 0x00A4
            or left.ch == 0x00B1
            or left.ch == 0x20AC
            or left.ch == 0x2116
        )
    )

    if not (relax_ns or relax_hh or relax_in or relax_ex or relax_po or relax_pr):
        return False

    # LB12 (GL x), LB12a ([^SP BA HY HH] x GL), LB13 (x [CL CP EX SY], except tailored EX).
    if (
        l == GL
        or (r == GL and not (l == SP or l == BA or l == HY or l == HH))
        or r == CL
        or r == CP
        or r == SY
        or (r == EX and not relax_ex)
    ):
        return False
    # LB14 (OP SP* x) and LB15a (QU_Pi SP* x).
    if l == OP or st.lb15a_qu or (l == SP and (st.sp_run == SpRun.Op or st.sp_run == SpRun.QuPi)):
        return False
    # LB15b (x SP* QU_Pf before closing/break/space context).
    if r == QU and right.is_pf:
        if _is_lb15b_follow(_peek_lb(b, after_right, r, opts)):
            return False
    # LB15c / LB15d (x IS; defer SP / IS NU to base UAX #14).
    if r == IS:
        return False
    # LB16 ((CL | CP) SP* x NS, except tailored NS) and LB17 (B2 SP* x B2).
    if (
        not relax_ns
        and r == NS
        and (l == CL or l == CP or (l == SP and st.sp_run == SpRun.ClCp))
    ) or (r == B2 and (l == B2 or (l == SP and st.sp_run == SpRun.B2))):
        return False
    # LB18 (SP /).
    if l == SP:
        return True
    # LB19 & LB19a (QU).
    if (r == QU and not right.is_pi) or (l == QU and not left.is_pf):
        return False
    if r == QU:
        var n = _peek_after(b, after_right, r, opts)
        if (not left.is_ea) or (not n) or (not n.value().tok.is_ea):
            return False
    if l == QU:
        if (not right.is_ea) or (not st.prev2) or (not st.prev2.value().is_ea):
            return False
    # LB20 (/ CB, CB /).
    if l == CB or r == CB:
        return True
    # LB21 (x [BA HH HY NS], BB x, except tailored HH/NS), LB21a (HL (HY|HH) x [^HL]),
    # LB22 (x IN, except tailored IN / IN).
    if (
        r == BA
        or r == HY
        or (r == HH and not relax_hh)
        or (r == NS and not relax_ns)
        or l == BB
        or (st.hl_hy and r != HL)
        or (r == IN and not relax_in)
    ):
        return False
    return True


def _eval_context[
    o: ImmOrigin
](st: RuleState, right: Tok, b: Span[UInt8, o], after_right: Int, opts: LineBreakOptions) -> Bool:
    var left = st.prev
    var l = left.lb
    var r = right.lb
    # LB14, LB15a, LB15b, LB15c, LB15d, LB16, LB17, LB18
    if l == OP or st.lb15a_qu:
        return False
    if l == SP:
        if st.sp_run == SpRun.Op or st.sp_run == SpRun.QuPi:
            return False  # LB14, LB15a
        if r == QU and right.is_pf:
            if _is_lb15b_follow(_peek_lb(b, after_right, r, opts)):
                return False  # LB15b
        if r == IS:
            var n1 = _peek_lb(b, after_right, r, opts)
            return Bool(n1) and n1.value() == NU  # LB15c vs LB15d
        if st.sp_run == SpRun.ClCp and r == NS:
            return False  # LB16
        if st.sp_run == SpRun.B2 and r == B2:
            return False  # LB17
        return True  # LB18
    if r == QU and right.is_pf:
        if _is_lb15b_follow(_peek_lb(b, after_right, r, opts)):
            return False  # LB15b
    # LB19 & LB19a
    if (r == QU and not right.is_pi) or (l == QU and not left.is_pf):
        return False
    if r == QU:
        if not left.is_ea:
            return False
        var n1 = _peek_after(b, after_right, r, opts)
        if (not n1) or (not n1.value().tok.is_ea):
            return False
    if l == QU:
        if (not right.is_ea) or (not st.prev2) or (not st.prev2.value().is_ea):
            return False
    # LB20
    if l == CB or r == CB:
        return True
    # LB20a
    if st.word_init_hy and (r == AL or r == HL):
        return False
    # LB21
    if r == BA or r == HH or r == HY or r == NS or l == BB:
        return False
    # LB21a
    if st.hl_hy and r != HL:
        return False
    # LB21b, LB22, LB23, LB23a, LB24
    if (
        (l == SY and r == HL)
        or r == IN
        or ((l == AL or l == HL) and r == NU)
        or (l == NU and (r == AL or r == HL))
        or (l == PR and (r == ID or r == EB or r == EM))
        or ((l == ID or l == EB or l == EM) and r == PO)
        or ((l == PR or l == PO) and (r == AL or r == HL))
        or ((l == AL or l == HL) and (r == PR or r == PO))
    ):
        return False
    # LB25
    if (st.nu == NuState.Close and (r == PO or r == PR)) or (
        st.nu == NuState.Tail and (r == PO or r == PR or r == NU)
    ):
        return False
    if (l == PR or l == PO) and r == OP:
        var n1 = _peek_after(b, after_right, r, opts)
        if n1:
            var pk = n1.value()
            if pk.tok.lb == NU:
                return False
            if pk.tok.lb == IS:
                var n2 = _peek_after(b, pk.pos, pk.tok.lb, opts)
                if n2 and n2.value().tok.lb == NU:
                    return False
    if (l == PR or l == PO or l == HY or l == IS) and r == NU:
        return False
    # LB26, LB27, LB28
    if (
        (l == JL and (r == JL or r == JV or r == H2 or r == H3))
        or ((l == JV or l == H2) and (r == JV or r == JT))
        or ((l == JT or l == H3) and r == JT)
        or ((l == JL or l == JV or l == JT or l == H2 or l == H3) and r == PO)
        or (l == PR and (r == JL or r == JV or r == JT or r == H2 or r == H3))
        or ((l == AL or l == HL) and (r == AL or r == HL))
    ):
        return False
    # LB28a
    if (
        (l == AP and _is_aksara_base(right))
        or (_is_aksara_base(left) and (r == VF or r == VI))
        or (st.ak_vi and (r == AK or right.is_dotted))
    ):
        return False
    if _is_aksara_base(left) and _is_aksara_base(right):
        var n1 = _peek_after(b, after_right, r, opts)
        if n1 and n1.value().tok.lb == VF:
            return False
    # LB29, LB30, LB30a, LB30b, LB31
    if (
        (l == IS and (r == AL or r == HL))
        or ((l == AL or l == HL or l == NU) and r == OP and not right.is_ea)
        or (l == CP and not left.is_ea and (r == AL or r == HL or r == NU))
        or (l == RI and r == RI and st.ri_odd)
        or ((l == EB or left.is_ext_pict_cn) and r == EM)
    ):
        return False
    return True


def line_break_boundaries(text: String, opts: LineBreakOptions) -> List[Int]:
    """UAX #14 + CSS Text 3 line break byte offsets (`0..=text.len()`); `[0]` for empty text."""
    if opts.strictness == LineBreakStrictness.Anywhere:
        return grapheme_boundaries(text)
    var out = List[Int]()
    out.append(0)
    var b = text.as_bytes()
    if len(b) == 0:
        return out^
    var break_all = opts.word_option == LineBreakWordOption.BreakAll
    var pos = utf8_len(b[0])
    var state = RuleState(_resolve_tok(cp_at(b, 0), opts), break_all)
    while pos < len(b):
        var cur_pos = pos
        var ch = cp_at(b, cur_pos)
        var after = cur_pos + utf8_len(b[cur_pos])
        pos = after
        var right = _resolve_tok(ch, opts)
        var raw_zwj = right.is_zwj
        var left_lb = state.prev.lb

        # LB9: X (CM | ZWJ)* -> X for non-barrier bases.
        if (right.lb == CM or right.lb == ZWJ_LB) and not _is_lb9_barrier(left_lb):
            state.after_zwj = raw_zwj
            continue
        _apply_lb10(right, break_all)

        # LB4..LB8a
        var is_break: Bool
        if left_lb == BK or left_lb == LF or left_lb == NL:
            is_break = True
        elif left_lb == CR:
            is_break = right.lb != LF
        elif (
            right.lb == BK
            or right.lb == CR
            or right.lb == LF
            or right.lb == NL
            or right.lb == SP
            or right.lb == ZW
        ):
            is_break = False
        elif state.sp_run == SpRun.Zw:
            is_break = True  # LB8: ZW SP* /
        elif (
            state.after_zwj
            or left_lb == WJ
            or right.lb == WJ
            or (
                opts.word_option == LineBreakWordOption.KeepAll
                and state.prev.is_keep_all
                and right.is_keep_all
            )
        ):
            is_break = False  # LB8a (ZWJ x), non-tailorable LB11 (WJ), or CSS keep-all
        elif (
            opts.strictness == LineBreakStrictness.Normal
            or opts.strictness == LineBreakStrictness.Loose
        ) and _allows_css_tailored_break(state, right, b, after, opts):
            is_break = True
        else:
            var cell = _pair_cell(left_lb, right.lb)
            if cell == 0:
                is_break = True
            elif cell == 1:
                is_break = False
            else:
                is_break = _eval_context(state, right, b, after, opts)

        state.advance_token(right, raw_zwj)
        if is_break:
            out.append(cur_pos)
    out.append(len(b))
    return out^
