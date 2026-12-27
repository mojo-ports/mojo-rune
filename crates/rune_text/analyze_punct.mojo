# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze_punct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Plain-ASCII + admitted punctuation/isolate fast paths of the analyzer.

Deviations from the Rust source: `Analyzer` methods are free functions taking `mut an: Analyzer`
(analyze_core.mojo cannot import this file); the 8-byte SWAR scans are plain byte loops; the Rust
`const` tables are `comptime` SIMD vectors; `LazyLbIter` is a lazily computed boundary list with a
cursor; the sink is `[S: AnalysisSink]` with `CharInfo` and `FlagByte` as the two sinks."""
from std.builtin.swap import swap

from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_text.break_override import chromium_break_override
from rune_unicode.linebreak import line_break_boundaries
from rune_unicode.script import Script
from rune_text.bidi_unicode import Whitespace, EmojiSegmentationCategory
from rune_text.bidi_ascii import (
    UI_PUNCT_COUNT,
    SLOT_NNBSP,
    SLOT_ZWSP,
    SLOT_LRI,
    SLOT_PDI,
    punct_char,
    punct_tok,
    decode_punct_at,
)
from rune_text.analyze_core import (
    Analyzer,
    Analysis,
    AnalysisSink,
    CharInfo,
    FlagByte,
    LineBreakConfig,
    LineBreakStrictness,
    NoWrapRange,
    F_GRAPHEME_START,
    F_L1_RESETTABLE,
    F_L1_X9_TRANSPARENT,
    FF_GRAPHEME_START,
    FF_WORD_BOUNDARY,
    FF_SOFT_WRAP,
    WB_OTHER,
    WB_CR,
    WB_LF,
    WB_ALETTER,
    WB_NUMERIC,
    WB_EXTENDNUMLET,
    WB_MIDNUMLET,
    WB_SINGLE_QUOTE,
    WB_MIDLETTER,
    WB_MIDNUM,
    WB_WSEGSPACE,
    WB_FORMAT,
    ascii_wb,
    ascii_base_info,
    ascii_is_word_boundary,
    line_break_options,
)

comptime WB_ASCII_COUNT = 11


# --------------------------------------------------------------------------- ASCII helpers
def _is_alpha(b: UInt8) -> Bool:
    return (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def chromium_break_override_ascii(pp_alnum: Bool, before: UInt8, after: UInt8) -> Bool:
    """Chromium's break override for printable ASCII `before`/`after` (`0x20..=0x7E`); False when
    `after == ' '` (UAX #14 LB7)."""
    if before == 45 and _is_digit(after):
        return pp_alnum
    if after == 32:
        return False
    var o = chromium_break_override(0, UInt32(before), UInt32(after))
    if o:
        return o.value()
    return False


def scan_printable_ascii_prefix[o: ImmOrigin](bytes: Span[UInt8, o], start: Int) -> Int:
    """Byte length of the longest printable-ASCII (`0x20..=0x7E`) prefix of `bytes[start:]`."""
    var i = start
    var n = len(bytes)
    while i < n and bytes[i] >= 0x20 and bytes[i] <= 0x7E:
        i += 1
    return i - start


def _compute_pair_wb() -> SIMD[DType.uint8, 128]:
    """`0` never breaks, `1` always breaks, `2` breaks iff `pp_wb != cur_wb`, `3` breaks iff
    `next_wb != p_wb`."""
    var reps = SIMD[DType.uint8, 4](WB_OTHER, WB_ALETTER, WB_NUMERIC, 0)
    var t = SIMD[DType.uint8, 128](1)
    for p in range(WB_ASCII_COUNT):
        for c in range(WB_ASCII_COUNT):
            var saw_t = False
            var saw_f = False
            var dep_pp = False
            var dep_n = False
            for i in range(3):
                for j in range(3):
                    var v = ascii_is_word_boundary(reps[i], UInt8(p), UInt8(c), reps[j])
                    if v:
                        saw_t = True
                    else:
                        saw_f = True
                    if v != ascii_is_word_boundary(WB_OTHER, UInt8(p), UInt8(c), reps[j]):
                        dep_pp = True
                    if v != ascii_is_word_boundary(reps[i], UInt8(p), UInt8(c), WB_OTHER):
                        dep_n = True
            var r: UInt8
            if not saw_f:
                r = 1
            elif not saw_t:
                r = 0
            elif dep_pp and not dep_n:
                r = 2
            else:
                r = 3
            t[p * WB_ASCII_COUNT + c] = r
    return t


comptime ASCII_PAIR_WB_TABLE = _compute_pair_wb()


def ascii_pair_wb(p: UInt8, c: UInt8) -> UInt8:
    return ASCII_PAIR_WB_TABLE[Int(p) * WB_ASCII_COUNT + Int(c)]


def punct_wb(slot: Int) -> UInt8:
    if slot == 0:
        return WB_MIDLETTER
    if slot == 6 or slot == 7:
        return WB_MIDNUMLET
    if slot == SLOT_NNBSP:
        return WB_EXTENDNUMLET
    if slot == SLOT_LRI or slot == SLOT_PDI:
        return WB_FORMAT
    return WB_OTHER


def next_non_format_wb[o: ImmOrigin](bytes: Span[UInt8, o], start: Int) -> UInt8:
    var pos = start
    while pos < len(bytes):
        var b = bytes[pos]
        if b < 0x80:
            return ascii_wb(b)
        var d = decode_punct_at(bytes, pos)
        if not d:
            return WB_OTHER
        var wb = punct_wb(d.value().slot)
        if wb != WB_FORMAT:
            return wb
        pos += d.value().len
    return WB_OTHER


def pair_wb[o: ImmOrigin](
    pp_wb: UInt8, p_wb: UInt8, cur_wb: UInt8, bytes: Span[UInt8, o], at: Int, tail_end: Int
) -> Bool:
    """Whether a word boundary precedes `bytes[at]`; the tail ends at `tail_end`, after which the
    next non-format scalar is looked up."""
    var r = ascii_pair_wb(p_wb, cur_wb)
    if r == 0:
        return False
    if r == 1:
        return True
    if r == 2:
        return pp_wb != cur_wb
    var next_wb: UInt8
    if at + 1 < tail_end:
        next_wb = ascii_wb(bytes[at + 1])
    else:
        next_wb = next_non_format_wb(bytes, tail_end)
    return next_wb != p_wb


def extend_printable_ascii_tail_into[S: AnalysisSink, o: ImmOrigin](
    mut out: List[S],
    bytes: Span[UInt8, o],
    tail_start: Int,
    tail_end: Int,
    p_b_in: UInt8,
    pp_alnum_in: Bool,
    mut pp_wb: UInt8,
    mut p_wb: UInt8,
):
    """Appends `S` entries for printable-ASCII `bytes[tail_start:tail_end]` following `p_b_in`;
    `bytes[tail_end:]` is the text after the tail."""
    var start = len(out)
    var length = tail_end - tail_start
    for _ in range(length):
        out.append(S.default_alpha())
    var p_b = p_b_in
    var pp_alnum = pp_alnum_in
    var l_pp_wb = pp_wb
    var l_p_wb = p_wb
    var off = 0
    while off < length:
        var at = tail_start + off
        var tb = bytes[at]
        if l_p_wb == WB_ALETTER and _is_alpha(tb):
            l_pp_wb = WB_ALETTER
            off += 1
            while off < length and _is_alpha(bytes[tail_start + off]):
                off += 1
            continue
        if l_p_wb == WB_WSEGSPACE:
            pp_alnum = False
            p_b = tb
            l_pp_wb = WB_WSEGSPACE
            if _is_alpha(tb):
                l_p_wb = WB_ALETTER
                out[start + off] = S.word_start_alpha()
            elif tb == 0x20:
                out[start + off] = S.space()
            else:
                l_p_wb = ascii_wb(tb)
                out[start + off] = S.from_ascii(
                    tb, FF_GRAPHEME_START | FF_WORD_BOUNDARY | FF_SOFT_WRAP
                )
        elif l_p_wb == WB_ALETTER or l_p_wb == WB_NUMERIC:
            if tb == 0x20:
                pp_alnum = True
                p_b = 0x20
                l_pp_wb = l_p_wb
                l_p_wb = WB_WSEGSPACE
                out[start + off] = S.space_wb()
            else:
                var twb = ascii_wb(tb)
                var tw = pair_wb(l_pp_wb, l_p_wb, twb, bytes, at, tail_end)
                out[start + off] = S.from_ascii(
                    tb, FF_GRAPHEME_START | (FF_WORD_BOUNDARY if tw else UInt8(0))
                )
                pp_alnum = True
                p_b = tb
                l_pp_wb = l_p_wb
                l_p_wb = twb
        else:
            var twb = ascii_wb(tb)
            var tw = pair_wb(l_pp_wb, l_p_wb, twb, bytes, at, tail_end)
            var tsw = chromium_break_override_ascii(pp_alnum, p_b, tb)
            out[start + off] = S.from_ascii(
                tb,
                FF_GRAPHEME_START
                | (FF_WORD_BOUNDARY if tw else UInt8(0))
                | (FF_SOFT_WRAP if tsw else UInt8(0)),
            )
            pp_alnum = False
            p_b = tb
            l_pp_wb = l_p_wb
            l_p_wb = twb
        off += 1
    pp_wb = l_pp_wb
    p_wb = l_p_wb


# --------------------------------------------------------------------------- line-break classes
comptime FLB_NONE: UInt8 = 0
comptime FLB_BARRIER: UInt8 = 1
comptime FLB_ZW: UInt8 = 2
comptime FLB_GL: UInt8 = 3
comptime FLB_AL_NU: UInt8 = 4
comptime FLB_OP: UInt8 = 5
comptime FLB_QU: UInt8 = 6
comptime FLB_BA_HY: UInt8 = 7
comptime FLB_IN: UInt8 = 8
comptime FLB_B2: UInt8 = 9
comptime FLB_CLOSE: UInt8 = 10
comptime FLB_CM: UInt8 = 11
comptime FLB_PR_PO: UInt8 = 12
comptime FLB_COUNT = 13

comptime FLB_RES_NO: UInt8 = 0
comptime FLB_RES_YES: UInt8 = 1
comptime FLB_RES_LOOSE: UInt8 = 2
comptime FLB_RES_FALLBACK: UInt8 = 3


def _compute_ascii_flb() -> SIMD[DType.uint8, 128]:
    var t = SIMD[DType.uint8, 128](FLB_AL_NU)
    t[32] = FLB_BARRIER
    t[13] = FLB_BARRIER
    t[10] = FLB_BARRIER
    t[40] = FLB_OP
    t[91] = FLB_OP
    t[123] = FLB_OP
    t[34] = FLB_QU
    t[39] = FLB_QU
    t[45] = FLB_BA_HY
    t[124] = FLB_BA_HY
    t[33] = FLB_CLOSE
    t[63] = FLB_CLOSE
    t[41] = FLB_CLOSE
    t[93] = FLB_CLOSE
    t[125] = FLB_CLOSE
    t[44] = FLB_CLOSE
    t[46] = FLB_CLOSE
    t[58] = FLB_CLOSE
    t[59] = FLB_CLOSE
    t[47] = FLB_CLOSE
    t[36] = FLB_PR_PO
    t[43] = FLB_PR_PO
    t[92] = FLB_PR_PO
    t[37] = FLB_PR_PO
    return t


comptime ASCII_FLB_TABLE = _compute_ascii_flb()


def punct_flb(slot: Int) -> UInt8:
    if slot <= 2:
        return FLB_AL_NU
    if slot == 3:
        return FLB_BA_HY
    if slot == 4:
        return FLB_B2
    if slot == 5:
        return FLB_IN
    if slot >= 6 and slot <= 9:
        return FLB_QU
    if slot == SLOT_NNBSP:
        return FLB_GL
    if slot == SLOT_ZWSP:
        return FLB_ZW
    if slot == SLOT_LRI or slot == SLOT_PDI:
        return FLB_CM
    return FLB_AL_NU


def compute_fast_ext_lb(eff_lb: UInt8, cur_lb: UInt8) -> UInt8:
    if cur_lb == FLB_ZW:
        return FLB_RES_NO  # LB7
    if eff_lb == FLB_ZW:
        return FLB_RES_YES  # LB8
    if cur_lb == FLB_CM:
        return FLB_RES_NO  # LB9
    if eff_lb == FLB_GL or eff_lb == FLB_OP or eff_lb == FLB_QU:
        return FLB_RES_NO  # LB12, LB14, LB19
    if cur_lb == FLB_GL and eff_lb == FLB_BA_HY:
        return FLB_RES_YES  # LB12a
    if cur_lb == FLB_GL or cur_lb == FLB_QU or cur_lb == FLB_CLOSE or cur_lb == FLB_BA_HY:
        return FLB_RES_NO
    if cur_lb == FLB_IN and eff_lb == FLB_IN:
        return FLB_RES_LOOSE
    if cur_lb == FLB_IN:
        return FLB_RES_NO
    if cur_lb == FLB_B2 and eff_lb != FLB_B2:
        return FLB_RES_YES
    if cur_lb == FLB_B2:
        return FLB_RES_NO
    if eff_lb == FLB_AL_NU:
        return FLB_RES_NO
    return FLB_RES_FALLBACK


def _compute_fast_ext_lb_table() -> SIMD[DType.uint8, 256]:
    var t = SIMD[DType.uint8, 256](FLB_RES_FALLBACK)
    for e in range(FLB_COUNT):
        for c in range(FLB_COUNT):
            t[e * FLB_COUNT + c] = compute_fast_ext_lb(UInt8(e), UInt8(c))
    return t


comptime FAST_EXT_LB_TABLE = _compute_fast_ext_lb_table()


def fast_ext_lb_raw(eff_lb: UInt8, cur_lb: UInt8) -> UInt8:
    return FAST_EXT_LB_TABLE[Int(eff_lb) * FLB_COUNT + Int(cur_lb)]


def fast_ext_lb(eff_lb: UInt8, cur_lb: UInt8, is_loose: Bool) -> Optional[Bool]:
    var r = fast_ext_lb_raw(eff_lb, cur_lb)
    if r == FLB_RES_NO:
        return Optional[Bool](False)
    if r == FLB_RES_YES:
        return Optional[Bool](True)
    if r == FLB_RES_LOOSE:
        return Optional[Bool](is_loose)
    return None


struct LazyLb(Movable):
    """Lazily computed UAX #14 boundary list with a forward cursor (Rust `LazyLbIter`)."""

    var bounds: List[Int]
    var loaded: Bool
    var cur: Int

    def __init__(out self):
        self.bounds = List[Int]()
        self.loaded = False
        self.cur = 0

    def query(
        mut self, text: String, line_break: LineBreakConfig, byte_pos: Int
    ) -> Bool:
        if not self.loaded:
            self.bounds = line_break_boundaries(text, line_break_options(line_break))
            self.loaded = True
        while self.cur < len(self.bounds) and self.bounds[self.cur] < byte_pos:
            self.cur += 1
        return self.cur < len(self.bounds) and self.bounds[self.cur] == byte_pos


# --------------------------------------------------------------------------- isolate levels
comptime MAX_LTR_ISOLATE_DEPTH = 62  # BidiLevel::MAX / 2


def reset_trailing_l1[S: AnalysisSink](
    mut levels: List[BidiLevel], info: List[S], para_start: Int, end: Int
):
    """UAX #9 L1 trailing reset (to base level 0) and X9/BN re-inheritance over `para_start..end`."""
    var saw_x9 = False
    var j = end
    while j > para_start:
        var idx = j - 1
        var ci = info[idx]
        if ci.l1_x9():
            saw_x9 = True
            j = idx
        elif ci.l1_reset():
            levels[idx] = BidiLevel(0)
            j = idx
        else:
            break
    if saw_x9:
        for k in range(j, end):
            if info[k].l1_x9():
                if k == para_start:
                    levels[k] = BidiLevel(0)
                else:
                    levels[k] = levels[k - 1]


struct LtrIsolateState(Copyable, ImplicitlyCopyable):
    var depth: Int
    var overflow_iso: Int
    var para_start: Int

    def __init__(out self, para_start: Int = 0):
        self.depth = 0
        self.overflow_iso = 0
        self.para_start = para_start

    def push_newline[S: AnalysisSink](mut self, mut levels: List[BidiLevel], info: List[S]):
        var ci = len(levels)
        levels.append(BidiLevel(0))
        reset_trailing_l1(levels, info, self.para_start, ci)
        self.depth = 0
        self.overflow_iso = 0
        self.para_start = ci + 1

    def push_ascii[S: AnalysisSink](
        mut self, b: UInt8, mut levels: List[BidiLevel], info: List[S]
    ):
        if b == 0x0D or b == 0x0A:
            self.push_newline(levels, info)
        else:
            levels.append(BidiLevel(UInt8(self.depth * 2)))

    def push_punct(mut self, slot: Int, mut levels: List[BidiLevel]):
        var lvl: BidiLevel
        if slot == SLOT_LRI:
            lvl = BidiLevel(UInt8(self.depth * 2))
            if self.depth < MAX_LTR_ISOLATE_DEPTH and self.overflow_iso == 0:
                self.depth += 1
            else:
                self.overflow_iso += 1
        elif slot == SLOT_PDI:
            if self.overflow_iso > 0:
                self.overflow_iso -= 1
            elif self.depth > 0:
                self.depth -= 1
            lvl = BidiLevel(UInt8(self.depth * 2))
        elif slot == SLOT_ZWSP:
            var ci = len(levels)
            if ci == self.para_start:
                lvl = BidiLevel(0)
            else:
                lvl = levels[ci - 1]
        else:
            lvl = BidiLevel(UInt8(self.depth * 2))
        levels.append(lvl)

    def finish[S: AnalysisSink](self, mut levels: List[BidiLevel], info: List[S]):
        reset_trailing_l1(levels, info, self.para_start, len(levels))


# --------------------------------------------------------------------------- materialize
def materialize_info(mut out: Analysis, text: String):
    """Expands compact 1-byte `fast_flags` into full `CharInfo`."""
    var keep = FF_GRAPHEME_START | FF_WORD_BOUNDARY | FF_SOFT_WRAP
    var bytes = text.as_bytes()
    out.info.reserve(len(out.fast_flags))
    if len(bytes) == len(out.fast_flags):
        for i in range(len(bytes)):
            out.info.append(CharInfo.from_ascii(bytes[i], out.fast_flags[i].v & keep))
    else:
        var i = 0
        for k in range(len(out.fast_flags)):
            var b = bytes[i]
            var ff = out.fast_flags[k].v
            if b < 0x80:
                i += 1
                out.info.append(CharInfo.from_ascii(b, ff & keep))
            else:
                var d = decode_punct_at(bytes, i).value()
                i += d.len
                out.info.append(CharInfo.from_punct(d.slot, ff & keep))
    out.fast_flags.clear()


# --------------------------------------------------------------------------- analyzer paths
def analyze_no_wrap_ascii_punct(
    mut an: Analyzer,
    text: String,
    base_dir: BaseDirection,
    byte_order_ltr: Bool,
    punct_mask: UInt16,
    mut out: Analysis,
):
    var bytes = text.as_bytes()
    out.info.reserve(len(bytes))
    var has_lri = (punct_mask & (UInt16(1) << UInt16(SLOT_LRI))) != 0
    var track = (not byte_order_ltr) and has_lri and base_dir != BaseDirection.Rtl
    var iso = LtrIsolateState(0)
    if track:
        out.levels.reserve(len(bytes))
    var i = 0
    var prev_cr = False
    while i < len(bytes):
        var b = bytes[i]
        if b < 0x80:
            var info = ascii_base_info(b)
            if not (prev_cr and b == 0x0A):
                info.flags |= F_GRAPHEME_START
            prev_cr = b == 0x0D
            out.info.append(info)
            if track:
                iso.push_ascii(b, out.levels, out.info)
            i += 1
        else:
            var d = decode_punct_at(bytes, i).value()
            var slot = d.slot
            if slot > SLOT_NNBSP:
                out.l1_count += 1
                if slot != SLOT_ZWSP:
                    out.isolate_count += 1
            prev_cr = False
            var info = CharInfo.from_punct(slot, 0)
            info.flags |= F_GRAPHEME_START
            out.info.append(info)
            if track:
                iso.push_punct(slot, out.levels)
            i += d.len
    if track:
        iso.finish(out.levels, out.info)
    elif (not byte_order_ltr) and base_dir == BaseDirection.Rtl:
        an.resolve_bidi(text, base_dir, byte_order_ltr, has_lri, out)
    an.fast_punct_hits += 1


@fieldwise_init
struct PunctResult(Copyable, ImplicitlyCopyable):
    var ok: Bool
    var saw_lri: Bool
    var has_iso: Bool


def try_analyze_ascii_punct_into[S: AnalysisSink](
    mut an: Analyzer,
    text: String,
    win_offset: Int,
    base_dir: BaseDirection,
    byte_order_ltr: Bool,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    ext_punct_mask: Optional[UInt16],
    mut sink: List[S],
    mut out: Analysis,
) -> PunctResult:
    var bytes = text.as_bytes()
    sink.reserve(len(bytes))
    var is_loose = line_break.strictness == LineBreakStrictness.Loose
    var track_iso = (not byte_order_ltr) and base_dir != BaseDirection.Rtl
    if track_iso and ext_punct_mask:
        track_iso = (ext_punct_mask.value() & (UInt16(1) << UInt16(SLOT_LRI))) != 0
    var iso_active = False
    var iso = LtrIsolateState(0)
    var saw_lri = False
    var saw_ext_punct = False
    var p_ch = Optional[UInt32]()
    var pp_wb = WB_OTHER
    var p_wb = WB_OTHER
    var prev_cr = False
    var prev_mand = False
    var wseg_clean = False
    var eff_lb = FLB_NONE
    var i = 0
    var lazy = LazyLb()
    while i < len(bytes):
        var b = bytes[i]
        if b >= 0x20 and b <= 0x7E:
            var run_end = i + 1 + scan_printable_ascii_prefix(bytes, i + 1)
            var cur_wb = ascii_wb(b)
            var is_w: Bool
            if i == 0 or (p_wb == WB_WSEGSPACE and cur_wb == WB_WSEGSPACE and not wseg_clean):
                is_w = True
            else:
                var next_wb = WB_OTHER
                if (
                    cur_wb == WB_MIDLETTER
                    or cur_wb == WB_MIDNUMLET
                    or cur_wb == WB_MIDNUM
                    or cur_wb == WB_SINGLE_QUOTE
                ):
                    if i + 1 < run_end:
                        next_wb = ascii_wb(bytes[i + 1])
                    else:
                        next_wb = next_non_format_wb(bytes, run_end)
                is_w = ascii_is_word_boundary(pp_wb, p_wb, cur_wb, next_wb)
            pp_wb = p_wb
            p_wb = cur_wb
            var is_sw = False
            if prev_mand or b == 0x20:
                is_sw = False
            elif p_ch:
                var fe = fast_ext_lb(eff_lb, ASCII_FLB_TABLE[Int(b)], is_loose)
                if fe:
                    is_sw = fe.value()
                else:
                    an.fast_punct_lb_fallbacks += 1
                    is_sw = lazy.query(text, line_break, i)
            var extra = FF_GRAPHEME_START
            if is_w:
                extra |= FF_WORD_BOUNDARY
            if is_sw:
                extra |= FF_SOFT_WRAP
            sink.append(S.from_ascii(b, extra))
            if i + 1 < run_end:
                var pa = False
                if p_ch:
                    var pc = p_ch.value()
                    pa = (pc >= 48 and pc <= 57) or (pc >= 65 and pc <= 90) or (pc >= 97 and pc <= 122)
                extend_printable_ascii_tail_into(sink, bytes, i + 1, run_end, b, pa, pp_wb, p_wb)
            if iso_active:
                var lv = BidiLevel(UInt8(iso.depth * 2))
                for _ in range(run_end - i):
                    out.levels.append(lv)
            var last_b = bytes[run_end - 1]
            p_ch = Optional[UInt32](UInt32(last_b))
            eff_lb = ASCII_FLB_TABLE[Int(last_b)]
            wseg_clean = p_wb == WB_WSEGSPACE
            prev_cr = False
            prev_mand = False
            i = run_end
        elif b == 0x0D or b == 0x0A:
            var extra = UInt8(0)
            if not (prev_cr and b == 0x0A):
                extra |= FF_GRAPHEME_START
            if not (p_wb == WB_CR and b == 0x0A):
                extra |= FF_WORD_BOUNDARY
            pp_wb = p_wb
            p_wb = WB_CR if b == 0x0D else WB_LF
            wseg_clean = False
            sink.append(S.from_ascii(b, extra))
            if iso_active:
                iso.push_newline(out.levels, sink)
            eff_lb = FLB_BARRIER
            p_ch = Optional[UInt32](UInt32(b))
            prev_cr = b == 0x0D
            prev_mand = True
            i += 1
        elif b < 0x80:
            return PunctResult(False, False, False)
        else:
            var dd = decode_punct_at(bytes, i)
            if not dd:
                return PunctResult(False, False, False)
            var slot = dd.value().slot
            var plen = dd.value().len
            var ch = punct_char(slot)
            var cur_wb = punct_wb(slot)
            var cur_lb = punct_flb(slot)
            if slot >= UI_PUNCT_COUNT:
                saw_ext_punct = True
                if slot > SLOT_NNBSP:
                    out.l1_count += 1
                    if slot != SLOT_ZWSP:
                        out.isolate_count += 1
                if slot == SLOT_LRI:
                    saw_lri = True
                    if track_iso and not iso_active:
                        var cur_len = len(sink)
                        out.levels.reserve(len(bytes))
                        for _ in range(cur_len):
                            out.levels.append(BidiLevel(0))
                        iso = LtrIsolateState(cur_len)
                        iso_active = True
            wseg_clean = False
            var is_w: Bool
            if cur_wb == WB_FORMAT:
                if i == 0 or p_wb == WB_CR or p_wb == WB_LF:
                    pp_wb = WB_OTHER
                    p_wb = WB_OTHER
                    is_w = True
                else:
                    is_w = False
            else:
                var boundary = i == 0
                if not boundary:
                    var next_wb = WB_OTHER
                    if (
                        cur_wb == WB_MIDLETTER
                        or cur_wb == WB_MIDNUMLET
                        or cur_wb == WB_MIDNUM
                        or cur_wb == WB_SINGLE_QUOTE
                    ):
                        next_wb = next_non_format_wb(bytes, i + plen)
                    boundary = ascii_is_word_boundary(pp_wb, p_wb, cur_wb, next_wb)
                pp_wb = p_wb
                p_wb = cur_wb
                is_w = boundary
            var is_sw = False
            if prev_mand:
                is_sw = False
            elif p_ch:
                if p_ch.value() == 0x20:
                    is_sw = True
                else:
                    var fe = fast_ext_lb(eff_lb, cur_lb, is_loose)
                    if fe:
                        is_sw = fe.value()
                    else:
                        an.fast_punct_lb_fallbacks += 1
                        is_sw = lazy.query(text, line_break, i)
            var extra = FF_GRAPHEME_START
            if is_w:
                extra |= FF_WORD_BOUNDARY
            if is_sw:
                extra |= FF_SOFT_WRAP
            sink.append(S.from_punct(slot, extra))
            if iso_active:
                iso.push_punct(slot, out.levels)
            if cur_lb == FLB_CM:
                if eff_lb == FLB_NONE or eff_lb == FLB_BARRIER or eff_lb == FLB_ZW:
                    eff_lb = FLB_AL_NU
            else:
                eff_lb = cur_lb
            p_ch = Optional[UInt32](ch)
            prev_cr = False
            prev_mand = False
            i += plen
    out.is_plain_ascii = False
    out.is_plain_ascii_or_ui_punct = not saw_ext_punct
    an.apply_no_wrap_ranges(text, win_offset, False, no_wrap_ranges, sink)
    if iso_active:
        iso.finish(out.levels, sink)
        return PunctResult(True, saw_lri, True)
    return PunctResult(True, saw_lri, False)


def try_analyze_ascii_punct_fast(
    mut an: Analyzer,
    text: String,
    win_offset: Int,
    base_dir: BaseDirection,
    byte_order_ltr: Bool,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    ext_punct_mask: Optional[UInt16],
    compact: Bool,
    mut out: Analysis,
) -> Bool:
    var res: PunctResult
    if compact:
        var sink = List[FlagByte]()
        swap(sink, out.fast_flags)
        res = try_analyze_ascii_punct_into(
            an, text, win_offset, base_dir, byte_order_ltr, line_break,
            no_wrap_ranges, ext_punct_mask, sink, out,
        )
        swap(sink, out.fast_flags)
    else:
        var sink = List[CharInfo]()
        swap(sink, out.info)
        res = try_analyze_ascii_punct_into(
            an, text, win_offset, base_dir, byte_order_ltr, line_break,
            no_wrap_ranges, ext_punct_mask, sink, out,
        )
        swap(sink, out.info)
    if not res.ok:
        out.clear()
        return False
    if (not res.has_iso) and (not byte_order_ltr) and base_dir == BaseDirection.Rtl:
        an.resolve_bidi(text, base_dir, byte_order_ltr, res.saw_lri, out)
    an.fast_punct_hits += 1
    return True
