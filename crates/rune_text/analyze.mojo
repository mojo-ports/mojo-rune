# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/analyze.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Analyzer::analyze`, `analyze_with_hint` and `analyze_window`: the dispatch between the plain
ASCII fast path, the ASCII+punctuation fast path (analyze_punct.mojo) and the full Unicode path.

The dictionary backend is a `RunSegmenter` value (`analyze*_with` take it; `analyze*` use the
platform one from segmenter_os.mojo, as Rust's `crate::segmenter::dictionary_words` does)."""
from rune_text_types.engine_types import BaseDirection, BidiLevel
from rune_text.bidi_ascii import (
    UI_PUNCT_COUNT,
    scan_plain_ascii_or_punct,
    is_plain_ascii_bytes,
)
from rune_text.analyze_core import (
    Analyzer,
    Analysis,
    AnalysisMode,
    LineBreakConfig,
    LineBreakStrictness,
    WordBreakMode,
    NoWrapRange,
    CharInfo,
    FlagByte,
    AnalysisSink,
    FF_GRAPHEME_START,
    FF_WORD_BOUNDARY,
    WB_OTHER,
    WB_CR,
    WB_LF,
    ascii_wb,
)
from rune_text.analyze_punct import (
    analyze_no_wrap_ascii_punct,
    try_analyze_ascii_punct_fast,
    extend_printable_ascii_tail_into,
    scan_printable_ascii_prefix,
)
from rune_text.segmenter import RunSegmenter, slice_str
from rune_text.segmenter_os import OsSegmenter


@fieldwise_init
struct AnalysisScanHint(Copyable, ImplicitlyCopyable):
    """Pre-scanned byte classification of the exact `text` passed to `analyze_with_hint`."""

    var is_plain_ascii: Bool
    var is_plain_ascii_or_ext_punct: Bool
    var has_newline: Bool
    var ext_punct_mask: UInt16
    var compact: Bool

    def with_compact(self, compact: Bool) -> AnalysisScanHint:
        return AnalysisScanHint(
            self.is_plain_ascii,
            self.is_plain_ascii_or_ext_punct,
            self.has_newline,
            self.ext_punct_mask,
            compact,
        )


def scan_hint(text: String) -> AnalysisScanHint:
    """Equivalent of `TextScanFlags::scan(text).analysis_hint()`."""
    var bytes = text.as_bytes()
    var plain = is_plain_ascii_bytes(bytes)
    var has_nl = False
    for i in range(len(bytes)):
        if bytes[i] == 0x0D or bytes[i] == 0x0A:
            has_nl = True
            break
    var sc = scan_plain_ascii_or_punct(bytes)
    var mask = UInt16(0)
    if sc:
        mask = sc.value().mask
    return AnalysisScanHint(plain, Bool(sc), has_nl, mask, False)


def try_analyze_ascii_fast_into[S: AnalysisSink](
    mut an: Analyzer,
    text: String,
    win_offset: Int,
    no_wrap_ranges: List[NoWrapRange],
    has_newline: Bool,
    mut sink: List[S],
):
    var bytes = text.as_bytes()
    sink.reserve(len(bytes))
    var pp_wb: UInt8
    var p_wb = WB_OTHER
    var prev_cr = False
    var i = 0
    while i < len(bytes):
        var b = bytes[i]
        if b == 0x0D or b == 0x0A:
            var extra = UInt8(0)
            if not (prev_cr and b == 0x0A):
                extra = FF_GRAPHEME_START | FF_WORD_BOUNDARY
            sink.append(S.from_ascii(b, extra))
            p_wb = WB_CR if b == 0x0D else WB_LF
            prev_cr = b == 0x0D
            i += 1
        else:
            var run_end = len(bytes)
            if has_newline:
                run_end = i + 1 + scan_printable_ascii_prefix(bytes, i + 1)
            sink.append(S.from_ascii(b, FF_GRAPHEME_START | FF_WORD_BOUNDARY))
            pp_wb = p_wb
            p_wb = ascii_wb(b)
            if i + 1 < run_end:
                extend_printable_ascii_tail_into(sink, bytes, i + 1, run_end, b, False, pp_wb, p_wb)
            prev_cr = False
            i = run_end
    an.apply_no_wrap_ranges(text, win_offset, True, no_wrap_ranges, sink)


def try_analyze_ascii_fast(
    mut an: Analyzer,
    text: String,
    win_offset: Int,
    base_dir: BaseDirection,
    byte_order_ltr: Bool,
    no_wrap_ranges: List[NoWrapRange],
    has_newline: Bool,
    compact: Bool,
    mut out: Analysis,
):
    if compact:
        try_analyze_ascii_fast_into(an, text, win_offset, no_wrap_ranges, has_newline, out.fast_flags)
    else:
        try_analyze_ascii_fast_into(an, text, win_offset, no_wrap_ranges, has_newline, out.info)
        if (not byte_order_ltr) and base_dir == BaseDirection.Rtl:
            an.resolve_bidi(text, base_dir, byte_order_ltr, False, out)


def analyze_no_wrap(
    mut an: Analyzer,
    text: String,
    base_dir: BaseDirection,
    byte_order_ltr: Bool,
    punct_mask: Optional[UInt16],
    mut out: Analysis,
):
    var bytes = text.as_bytes()
    var ascii_only = True
    for i in range(len(bytes)):
        if bytes[i] >= 0x80:
            ascii_only = False
            break
    if (not ascii_only) and punct_mask:
        analyze_no_wrap_ascii_punct(an, text, base_dir, byte_order_ltr, punct_mask.value(), out)
        return
    an.analyze_no_wrap(text, base_dir, byte_order_ltr, out)


def analyze_with_hint_with[D: RunSegmenter](
    mut an: Analyzer,
    text: String,
    base_direction: BaseDirection,
    mode: AnalysisMode,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    hint: Optional[AnalysisScanHint],
    mut out: Analysis,
    mut seg: D,
):
    var bytes = text.as_bytes()
    an.analyze_calls += 1
    an.analyzed_bytes += len(bytes)
    out.clear()
    if len(bytes) == 0:
        if (not mode.byte_order_ltr) and base_direction == BaseDirection.Rtl:
            out.paragraph_level = BidiLevel(1)
        out.analyzed_text_len = Optional[Int](0)
        return
    var can_fast_wrap = (
        (not mode.no_wrap)
        and line_break.strictness != LineBreakStrictness.Anywhere
        and line_break.word_break == WordBreakMode.Normal
    )
    var compact = False
    if can_fast_wrap and hint:
        compact = hint.value().compact and (
            mode.byte_order_ltr or base_direction != BaseDirection.Rtl
        )
    var plain: Bool
    if hint:
        plain = hint.value().is_plain_ascii
    else:
        plain = is_plain_ascii_bytes(bytes)
    if plain:
        out.is_plain_ascii = True
        out.is_plain_ascii_or_ui_punct = True
        if mode.no_wrap:
            analyze_no_wrap(an, text, base_direction, mode.byte_order_ltr, None, out)
        elif can_fast_wrap:
            var has_nl = True
            if hint:
                has_nl = hint.value().has_newline
            try_analyze_ascii_fast(
                an, text, 0, base_direction, mode.byte_order_ltr, no_wrap_ranges,
                has_nl, compact, out,
            )
        else:
            an.analyze_full(
                text, 0, base_direction, mode.byte_order_ltr, line_break,
                no_wrap_ranges, out, seg,
            )
    elif can_fast_wrap:
        var skip = False
        if hint:
            skip = not hint.value().is_plain_ascii_or_ext_punct
        var mask = Optional[UInt16]()
        if hint:
            mask = Optional[UInt16](hint.value().ext_punct_mask)
        if skip or not try_analyze_ascii_punct_fast(
            an, text, 0, base_direction, mode.byte_order_ltr, line_break,
            no_wrap_ranges, mask, compact, out,
        ):
            an.analyze_full(
                text, 0, base_direction, mode.byte_order_ltr, line_break,
                no_wrap_ranges, out, seg,
            )
    else:
        var mask = Optional[UInt16]()
        if hint:
            if hint.value().is_plain_ascii_or_ext_punct:
                mask = Optional[UInt16](hint.value().ext_punct_mask)
        else:
            var sc = scan_plain_ascii_or_punct(bytes)
            if sc:
                mask = Optional[UInt16](sc.value().mask)
        out.is_plain_ascii_or_ui_punct = Bool(mask) and (
            (mask.value() >> UInt16(UI_PUNCT_COUNT)) == 0
        )
        if mode.no_wrap:
            analyze_no_wrap(an, text, base_direction, mode.byte_order_ltr, mask, out)
        else:
            an.analyze_full(
                text, 0, base_direction, mode.byte_order_ltr, line_break,
                no_wrap_ranges, out, seg,
            )
    out.analyzed_text_len = Optional[Int](len(bytes))


def analyze_with[D: RunSegmenter](
    mut an: Analyzer,
    text: String,
    base_direction: BaseDirection,
    mode: AnalysisMode,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    mut out: Analysis,
    mut seg: D,
):
    analyze_with_hint_with(
        an, text, base_direction, mode, line_break, no_wrap_ranges, None, out, seg
    )


def analyze(
    mut an: Analyzer,
    text: String,
    base_direction: BaseDirection,
    mode: AnalysisMode,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    mut out: Analysis,
):
    """Analyzes `text` into `out` in a single pass, using the platform dictionary segmenter."""
    var seg = OsSegmenter()
    analyze_with_hint_with(
        an, text, base_direction, mode, line_break, no_wrap_ranges, None, out, seg
    )


def analyze_hinted(
    mut an: Analyzer,
    text: String,
    base_direction: BaseDirection,
    mode: AnalysisMode,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    hint: AnalysisScanHint,
    mut out: Analysis,
):
    var seg = OsSegmenter()
    analyze_with_hint_with(
        an, text, base_direction, mode, line_break, no_wrap_ranges,
        Optional[AnalysisScanHint](hint), out, seg,
    )


def analyze_window[D: RunSegmenter](
    mut an: Analyzer,
    new_text: String,
    win_start: Int,
    win_end: Int,
    base_direction: BaseDirection,
    mode: AnalysisMode,
    line_break: LineBreakConfig,
    no_wrap_ranges: List[NoWrapRange],
    whole_text_is_plain_ascii: Bool,
    mut out: Analysis,
    mut seg: D,
):
    """Analyzes only `new_text[win_start:win_end]`, counting only the window's bytes."""
    var win_text = slice_str(new_text, win_start, win_end)
    var wb = win_text.as_bytes()
    an.analyze_calls += 1
    an.analyzed_bytes += len(wb)
    out.clear()
    if len(wb) == 0:
        if (not mode.byte_order_ltr) and base_direction == BaseDirection.Rtl:
            out.paragraph_level = BidiLevel(1)
        out.is_plain_ascii = whole_text_is_plain_ascii
        out.is_plain_ascii_or_ui_punct = whole_text_is_plain_ascii
        out.analyzed_text_len = None
        return
    var win_is_plain = is_plain_ascii_bytes(wb)
    if mode.no_wrap:
        analyze_no_wrap(an, win_text, base_direction, mode.byte_order_ltr, None, out)
    elif (
        win_is_plain
        and line_break.strictness != LineBreakStrictness.Anywhere
        and line_break.word_break == WordBreakMode.Normal
    ):
        try_analyze_ascii_fast(
            an, win_text, win_start, base_direction, mode.byte_order_ltr,
            no_wrap_ranges, True, False, out,
        )
    else:
        an.analyze_full(
            win_text, win_start, base_direction, mode.byte_order_ltr, line_break,
            no_wrap_ranges, out, seg,
        )
    out.is_plain_ascii = whole_text_is_plain_ascii
    out.is_plain_ascii_or_ui_punct = whole_text_is_plain_ascii
    out.analyzed_text_len = None
