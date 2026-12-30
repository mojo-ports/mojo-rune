# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/pretty.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pretty-wrap line-break helpers and Chromium's bounded score breaker.

Scratch storage is explicit in Mojo, so callers own the break, interval, and score lists. The
TextSystem integration is added with TextSystem in step 50.1.
"""
from std.collections import List
from rune_text.analyze import analyze_with
from rune_text.analyze_core import (
    Analysis,
    AnalysisMode,
    Analyzer,
    LineBreakConfig,
    NoWrapRange,
    dict_language,
)
from rune_text.segmenter_os import OsSegmenter
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import PositionedItem, get as get_line
from rune_text_types.engine_types import BaseDirection, BreakReason, InlineBoxKind
from rune_unicode.linebreak import LineBreakOptions, line_break_boundaries
from rune_unicode.lookup import lookup
from rune_unicode.enums import WordBreak
from rune_unicode.script import Script
from rune_unicode.utf8 import cp_at, cp_len


comptime MAX_LINES = 4
comptime ORPHANS_PENALTY: Float32 = 10_000.0
comptime OVERFULL: Float32 = 1.0e12
comptime LAST_LINE_PENALTY: Float32 = 4.0
comptime EPSILON: Float32 = 1.0 / 64.0
comptime MAX_RETAINED_CAP = 1024
comptime ACTIVE_TRIM_CAP = 256


@fieldwise_init
struct Candidate(Copyable, ImplicitlyCopyable):
    var at: Int
    var no_break: Float32
    var if_break: Float32
    var penalty: Float32


@fieldwise_init
struct BoxInfo(Copyable, ImplicitlyCopyable):
    var index: Int
    var keep_with_prev: Bool
    var keep_with_next: Bool
    var transparent_zero: Bool


struct PrettyScratch(Movable):
    """Caller-owned sequential scratch; replaces Rust thread-local storage."""
    var breaks: List[Int]
    var norm_no_wrap: List[Tuple[Int, Int]]
    var box_forbid: List[Tuple[Int, Int]]
    var clusters: List[Tuple[Int, Float32, Float32, Bool]]
    var cands: List[Candidate]
    var scores: List[Tuple[Float32, Int, Int]]
    var boxes: List[BoxInfo]
    var box_ids: List[UInt64]
    var out: List[Tuple[Tuple[Int, Int], Float32]]
    var analyzer: Analyzer
    var analysis: Analysis
    var segmenter: OsSegmenter

    def __init__(out self):
        self.breaks = List[Int]()
        self.norm_no_wrap = List[Tuple[Int, Int]]()
        self.box_forbid = List[Tuple[Int, Int]]()
        self.clusters = List[Tuple[Int, Float32, Float32, Bool]]()
        self.cands = List[Candidate]()
        self.scores = List[Tuple[Float32, Int, Int]]()
        self.boxes = List[BoxInfo]()
        self.box_ids = List[UInt64]()
        self.out = List[Tuple[Tuple[Int, Int], Float32]]()
        self.analyzer = Analyzer()
        self.analysis = Analysis()
        self.segmenter = OsSegmenter()

    def clear(mut self):
        self.breaks.clear()
        self.norm_no_wrap.clear()
        self.box_forbid.clear()
        self.clusters.clear()
        self.cands.clear()
        self.scores.clear()
        self.boxes.clear()
        self.box_ids.clear()
        self.out.clear()
        self.analysis.clear()

    def clear_all(mut self):
        self.breaks = List[Int]()
        self.norm_no_wrap = List[Tuple[Int, Int]]()
        self.box_forbid = List[Tuple[Int, Int]]()
        self.clusters = List[Tuple[Int, Float32, Float32, Bool]]()
        self.cands = List[Candidate]()
        self.scores = List[Tuple[Float32, Int, Int]]()
        self.boxes = List[BoxInfo]()
        self.box_ids = List[UInt64]()
        self.out = List[Tuple[Tuple[Int, Int], Float32]]()
        self.analyzer = Analyzer()
        self.analysis = Analysis()
        self.segmenter = OsSegmenter()

    def trim_to(mut self, max_cap: Int):
        self.breaks.clear()
        if self.breaks.capacity() > max_cap:
            self.breaks = List[Int]()
        self.norm_no_wrap.clear()
        if self.norm_no_wrap.capacity() > max_cap:
            self.norm_no_wrap = List[Tuple[Int, Int]]()
        self.box_forbid.clear()
        if self.box_forbid.capacity() > max_cap:
            self.box_forbid = List[Tuple[Int, Int]]()
        self.clusters.clear()
        if self.clusters.capacity() > max_cap:
            self.clusters = List[Tuple[Int, Float32, Float32, Bool]]()
        self.cands.clear()
        if self.cands.capacity() > max_cap:
            self.cands = List[Candidate]()
        self.scores.clear()
        if self.scores.capacity() > max_cap:
            self.scores = List[Tuple[Float32, Int, Int]]()
        self.boxes.clear()
        if self.boxes.capacity() > max_cap:
            self.boxes = List[BoxInfo]()
        self.box_ids.clear()
        if self.box_ids.capacity() > max_cap:
            self.box_ids = List[UInt64]()
        self.out.clear()
        if self.out.capacity() > max_cap:
            self.out = List[Tuple[Tuple[Int, Int], Float32]]()


struct NoWrapCursor(Movable):
    var ranges: List[Tuple[Int, Int]]
    var index: Int
    var last: Int

    def __init__(out self, var ranges: List[Tuple[Int, Int]]):
        self.ranges = ranges^
        self.index = 0
        self.last = 0

    def contains(mut self, at: Int) -> Bool:
        if len(self.ranges) == 0:
            return False
        if at < self.last:
            var lo = 0
            var hi = len(self.ranges)
            while lo < hi:
                var mid = lo + (hi - lo) // 2
                if self.ranges[mid][1] <= at:
                    lo = mid + 1
                else:
                    hi = mid
            self.index = lo
        self.last = at
        while self.index < len(self.ranges) and self.ranges[self.index][1] <= at:
            self.index += 1
        return (
            self.index < len(self.ranges)
            and self.ranges[self.index][0] < at
        )


def is_normalized_no_wrap(ranges: List[Tuple[Int, Int]]) -> Bool:
    var prev_end = 0
    for i in range(len(ranges)):
        var start = ranges[i][0]
        var end = ranges[i][1]
        if start >= end or start < prev_end:
            return False
        prev_end = end
    return True


def normalize_no_wrap_into(
    ranges: List[Tuple[Int, Int]], mut out: List[Tuple[Int, Int]]
):
    out.clear()
    for i in range(len(ranges)):
        if ranges[i][0] < ranges[i][1]:
            out.append(ranges[i])
    # Stable insertion sort matches the source's total ordering for all integer ranges.
    for i in range(1, len(out)):
        var item = out[i]
        var j = i
        while j > 0 and item < out[j - 1]:
            out[j] = out[j - 1]
            j -= 1
        out[j] = item
    if len(out) < 2:
        return
    var merged = List[Tuple[Int, Int]]()
    var current = out[0]
    for i in range(1, len(out)):
        var nxt = out[i]
        # Strict overlap merges; touching ranges keep a legal break at their seam.
        if nxt[0] < current[1]:
            current = (current[0], max(current[1], nxt[1]))
        else:
            merged.append(current)
            current = nxt
    merged.append(current)
    out.clear()
    for i in range(len(merged)):
        out.append(merged[i])


def _analyze_sea_run(
    slice: String,
    run_start: Int,
    run_end: Int,
    span_start: Int,
    span_end: Int,
    no_wrap_ranges: List[Tuple[Int, Int]],
    mut cursor: NoWrapCursor,
    mut breaks: List[Int],
    mut analyzer: Analyzer,
    mut analysis: Analysis,
    mut segmenter: OsSegmenter,
):
    var run = String(unsafe_from_utf8=slice.as_bytes()[run_start:run_end])
    var no_wrap = List[NoWrapRange]()
    analyze_with(
        analyzer,
        run,
        BaseDirection.Auto,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        no_wrap,
        analysis,
        segmenter,
    )
    var pos = run_start
    var ci = 0
    var bytes = slice.as_bytes()
    while pos < run_end and ci < len(analysis.info):
        var rel = pos
        var cp = cp_at(bytes, pos)
        if rel > run_start and analysis.info[ci].is_soft_wrap_before():
            var at = span_start + rel
            if at > span_start and at < span_end and not cursor.contains(at):
                breaks.append(at)
        pos += cp_len(cp)
        ci += 1


def merge_os_sea_line_breaks(
    slice: String,
    span_start: Int,
    span_end: Int,
    no_wrap_ranges: List[Tuple[Int, Int]],
    mut breaks: List[Int],
    mut analyzer: Analyzer,
    mut analysis: Analysis,
    mut segmenter: OsSegmenter,
):
    """Merge OS dictionary break points for Thai, Lao, Khmer, and Myanmar runs."""
    var bytes = slice.as_bytes()
    var ascii = True
    for i in range(len(bytes)):
        if bytes[i] >= 0x80:
            ascii = False
            break
    if ascii:
        return
    var before = len(breaks)
    var cursor_ranges = List[Tuple[Int, Int]]()
    for i in range(len(no_wrap_ranges)):
        cursor_ranges.append(no_wrap_ranges[i])
    var cursor = NoWrapCursor(cursor_ranges^)
    var open = Optional[Tuple[Int, String, Bool]]()
    var pos = 0
    while pos < len(bytes):
        var at = pos
        var cp = cp_at(bytes, pos)
        pos += cp_len(cp)
        var props = lookup(cp)
        var script = props.script()
        var word = props.word_break()
        var starts = dict_language(script)
        if (
            word == WordBreak.Numeric
            or word == WordBreak.Extend
            or word == WordBreak.Format
            or word == WordBreak.ZWJ
        ):
            starts = None
        if open:
            var current = open.value()
            var continues = (
                script == Script.Inherited
                or props.general_category().is_mark()
                or cp == 0x200C
                or cp == 0x200D
                or cp == 0x30FC
            )
            if continues or (starts and starts.value() == current[1]):
                continue
            if current[2]:
                var chars = 0
                var scan = current[0]
                while scan < at:
                    scan += cp_len(cp_at(bytes, scan))
                    chars += 1
                if chars > 1:
                    _analyze_sea_run(
                        slice,
                        current[0],
                        at,
                        span_start,
                        span_end,
                        no_wrap_ranges,
                        cursor,
                        breaks,
                        analyzer,
                        analysis,
                        segmenter,
                    )
        if starts:
            var lang = starts.value()
            var is_sa = lang != "ja"
            open = Optional[Tuple[Int, String, Bool]]((at, lang, is_sa))
        else:
            open = None
    if open and open.value()[2]:
        var current = open.value()
        var chars = 0
        var scan = current[0]
        while scan < len(bytes):
            scan += cp_len(cp_at(bytes, scan))
            chars += 1
        if chars > 1:
            _analyze_sea_run(
                slice,
                current[0],
                len(bytes),
                span_start,
                span_end,
                no_wrap_ranges,
                cursor,
                breaks,
                analyzer,
                analysis,
                segmenter,
            )
    if len(breaks) > before:
        for i in range(before + 1, len(breaks)):
            var item = breaks[i]
            var j = i
            while j > 0 and item < breaks[j - 1]:
                breaks[j] = breaks[j - 1]
                j -= 1
            breaks[j] = item
        var sorted = List[Int]()
        for i in range(len(breaks)):
            if len(sorted) == 0 or sorted[len(sorted) - 1] != breaks[i]:
                sorted.append(breaks[i])
        breaks.clear()
        for i in range(len(sorted)):
            breaks.append(sorted[i])


def line_breaks_into(
    text: String,
    start: Int,
    end: Int,
    no_wrap_ranges: List[Tuple[Int, Int]],
    mut breaks: List[Int],
):
    var scratch = PrettyScratch()
    line_breaks_into_scratch(text, start, end, no_wrap_ranges, scratch)
    breaks.clear()
    for i in range(len(scratch.breaks)):
        breaks.append(scratch.breaks[i])


def line_breaks_into_scratch(
    text: String,
    start: Int,
    end: Int,
    no_wrap_ranges: List[Tuple[Int, Int]],
    mut scratch: PrettyScratch,
):
    scratch.breaks.clear()
    scratch.norm_no_wrap.clear()
    if start < 0 or end < start or end > text.byte_length():
        return
    if is_normalized_no_wrap(no_wrap_ranges):
        for i in range(len(no_wrap_ranges)):
            scratch.norm_no_wrap.append(no_wrap_ranges[i])
    else:
        normalize_no_wrap_into(no_wrap_ranges, scratch.norm_no_wrap)
    var bytes = text.as_bytes()
    var slice = String(unsafe_from_utf8=bytes[start:end])
    var raw = line_break_boundaries(slice, LineBreakOptions.default())
    var first = 0
    while first < len(scratch.norm_no_wrap) and scratch.norm_no_wrap[first][1] <= start:
        first += 1
    var relevant = List[Tuple[Int, Int]]()
    for i in range(first, len(scratch.norm_no_wrap)):
        relevant.append(scratch.norm_no_wrap[i])
    var cursor_ranges = List[Tuple[Int, Int]]()
    for i in range(len(relevant)):
        cursor_ranges.append(relevant[i])
    var cursor = NoWrapCursor(cursor_ranges^)
    for i in range(len(raw)):
        var at = start + raw[i]
        if at > start and at < end and not cursor.contains(at):
            scratch.breaks.append(at)
    merge_os_sea_line_breaks(
        slice,
        start,
        end,
        relevant,
        scratch.breaks,
        scratch.analyzer,
        scratch.analysis,
        scratch.segmenter,
    )


def line_breaks(
    text: String,
    start: Int,
    end: Int,
    no_wrap_ranges: List[Tuple[Int, Int]],
) -> List[Int]:
    var scratch = PrettyScratch()
    line_breaks_into_scratch(text, start, end, no_wrap_ranges, scratch)
    var out = List[Int]()
    for i in range(len(scratch.breaks)):
        out.append(scratch.breaks[i])
    return out^


def is_hws(ch: UInt32) -> Bool:
    return (
        ch == 0x20
        or ch == 0x09
        or ch == 0x00A0
        or ch == 0x1680
        or (ch >= 0x2000 and ch <= 0x200A)
        or ch == 0x202F
        or ch == 0x205F
        or ch == 0x3000
    )


def _is_utf8_boundary(text: String, at: Int) -> Bool:
    var bytes = text.as_bytes()
    if at < 0 or at > len(bytes):
        return False
    if at == 0 or at == len(bytes):
        return True
    return (bytes[at] & UInt8(0xC0)) != UInt8(0x80)


def _trim_end_hws_start(text: String, end: Int) -> Int:
    var bytes = text.as_bytes()
    var pos = 0
    var last_non_hws_end = 0
    while pos < end:
        var cp = cp_at(bytes, pos)
        var next = pos + cp_len(cp)
        if not is_hws(cp):
            last_non_hws_end = next
        pos = next
    return last_non_hws_end


def _trim_start_hws_end(text: String, start: Int) -> Int:
    var bytes = text.as_bytes()
    var pos = start
    while pos < len(bytes):
        var cp = cp_at(bytes, pos)
        if not is_hws(cp):
            break
        pos += cp_len(cp)
    return pos


def build_box_forbid(
    text: String, boxes: List[BoxInfo], mut out: List[Tuple[Int, Int]]
):
    out.clear()
    var text_len = text.byte_length()
    for i in range(len(boxes)):
        var info = boxes[i]
        if not info.keep_with_prev and not info.keep_with_next:
            continue
        var at = info.index
        var on_boundary = at <= text_len and _is_utf8_boundary(text, at)
        var prev_ws = (
            _trim_end_hws_start(text, at)
            if info.keep_with_prev and on_boundary
            else at
        )
        var after_ws = (
            _trim_start_hws_end(text, at)
            if info.keep_with_next and on_boundary
            else at
        )
        if info.keep_with_prev:
            out.append((prev_ws, after_ws))
        elif after_ws > at:
            out.append((at + 1, after_ws))
    for i in range(1, len(out)):
        var item = out[i]
        var j = i
        while j > 0 and item < out[j - 1]:
            out[j] = out[j - 1]
            j -= 1
        out[j] = item
    if len(out) < 2:
        return
    var merged = List[Tuple[Int, Int]]()
    var current = out[0]
    for i in range(1, len(out)):
        var nxt = out[i]
        if nxt[0] <= current[1]:
            current = (current[0], max(current[1], nxt[1]))
        else:
            merged.append(current)
            current = nxt
    merged.append(current)
    out.clear()
    for i in range(len(merged)):
        out.append(merged[i])


def filter_breaks_by_forbid(
    forbid: List[Tuple[Int, Int]], mut breaks: List[Int]
):
    if len(forbid) == 0 or len(breaks) == 0:
        return
    var kept = List[Int]()
    var fi = 0
    var last_break = 0
    for bi in range(len(breaks)):
        var at = breaks[bi]
        if at < last_break:
            fi = 0
            while fi < len(forbid) and forbid[fi][1] < at:
                fi += 1
        last_break = at
        while fi < len(forbid) and forbid[fi][1] < at:
            fi += 1
        if fi >= len(forbid) or at < forbid[fi][0]:
            kept.append(at)
    breaks.clear()
    for i in range(len(kept)):
        breaks.append(kept[i])


def optimal(
    cands: List[Candidate],
    fit: Float32,
    first_indent: Float32,
    cont_indent: Float32,
    line_penalty: Float32,
    expected_lines: Int,
    mut scores: List[Tuple[Float32, Int, Int]],
) -> Optional[List[Int]]:
    scores.clear()
    scores.append((Float32(0.0), 0, 0))
    if len(cands) < 2 or expected_lines < 1 or expected_lines > MAX_LINES:
        return None
    var active = 1
    var cont_fit = fit - cont_indent
    for end in range(1, len(cands)):
        var last_line = end == len(cands) - 1
        var best = Float32(3.402823466e38)
        var best_prev = 0
        var best_hope: Float32 = 0.0
        var delta = (fit - first_indent) - cands[end].if_break
        var width_score: Float32 = 0.0
        var extra: Float32 = 0.0
        if delta < 0.0:
            width_score = OVERFULL
        elif last_line:
            extra = LAST_LINE_PENALTY * cands[0].penalty
        else:
            width_score = delta * delta
        var score = scores[0][0] + width_score + extra
        if score <= best:
            best = score
            best_prev = 0
        var start_edge = cands[end].if_break - cont_fit
        var start = active
        while start < end:
            var cur = start
            start += 1
            var start_score = scores[cur][0]
            if start_score + best_hope >= best:
                continue
            delta = cands[cur].no_break - start_edge
            width_score = 0.0
            extra = 0.0
            if delta < 0.0:
                width_score = OVERFULL
                active = cur + 1
            elif last_line:
                extra = LAST_LINE_PENALTY * cands[cur].penalty
            else:
                width_score = delta * delta
                best_hope = width_score
            score = start_score + width_score + extra
            if score <= best:
                best = score
                best_prev = cur
        scores.append((best + cands[end].penalty + line_penalty, best_prev, scores[best_prev][2] + 1))
    var count = scores[len(cands) - 1][2]
    if count != expected_lines or count > MAX_LINES:
        return None
    var out = List[Int](length=count, fill=0)
    var k = count
    var i = len(cands) - 1
    while i > 0:
        k -= 1
        out[k] = i
        i = scores[i][1]
    return Optional[List[Int]](out^)


def _paragraph_end(layout: BrokenParagraph, start: Int) -> Int:
    var end = start
    while (
        end + 1 < len(layout.lines)
        and layout.lines[end].break_reason() != BreakReason.Explicit
    ):
        end += 1
    return end


def _is_sliceable(line_range: Tuple[Int, Int], text_len: Int) -> Bool:
    return line_range[0] <= line_range[1] and line_range[1] <= text_len


def _eligible_cont_px(
    mut layout: BrokenParagraph,
    text: String,
    start: Int,
    end: Int,
    max_width: Float32,
) -> Optional[Float32]:
    if end <= start:
        return None
    var first = get_line(layout, start)
    var second = get_line(layout, start + 1)
    var last = get_line(layout, end)
    if not first or not second or not last:
        return None
    var m0 = first.value().metrics()
    var m1 = second.value().metrics()
    var m = last.value().metrics()
    var cont_px = m1.indent + max(m1.inline_min_coord - m0.inline_min_coord, Float32(0.0))
    var last_room = max(max_width - cont_px, Float32(0.0))
    if last_room <= 0.0 or m.advance - m.hanging_advance >= last_room / 3.0:
        return None
    if last.value().break_reason() == BreakReason.Emergency:
        return None
    var last_range = last.value().text_range()
    if not _is_sliceable(last_range, text.byte_length()):
        return None
    var bytes = text.as_bytes()
    var pos = last_range[0]
    while pos < last_range[1]:
        var cp = cp_at(bytes, pos)
        if cp >= 0x2066 and cp <= 0x2069:
            return None
        pos += cp_len(cp)
    for idx in range(start, end):
        var current = get_line(layout, idx)
        if not current:
            return None
        if (
            not _is_sliceable(current.value().text_range(), text.byte_length())
            or current.value().break_reason() == BreakReason.Emergency
        ):
            return None
    for idx in range(start, end + 1):
        var current = get_line(layout, idx)
        if not current:
            return None
        var runs = current.value().runs()
        var run = runs.next()
        while run:
            if run.value().is_rtl():
                return None
            run = runs.next()
    return Optional[Float32](cont_px)


def _load_boxes(mut layout: BrokenParagraph, mut scratch: PrettyScratch):
    scratch.boxes.clear()
    scratch.box_ids.clear()
    for i in range(len(layout.shaped.inline_boxes)):
        var box = layout.shaped.inline_boxes[i].inline_box
        if box.kind != InlineBoxKind.InFlow:
            continue
        var found = False
        for j in range(len(scratch.box_ids)):
            if scratch.box_ids[j] == box.id:
                found = True
                break
        if found:
            continue
        scratch.box_ids.append(box.id)
        scratch.boxes.append(
            BoxInfo(
                box.index,
                box.keep_with_prev,
                box.keep_with_next,
                box.transparent_break and box.width == 0.0,
            )
        )


def _box_for_id(scratch: PrettyScratch, id: UInt64) -> Optional[BoxInfo]:
    for i in range(len(scratch.box_ids)):
        if scratch.box_ids[i] == id:
            return Optional[BoxInfo](scratch.boxes[i])
    return None


def _end_before(scratch: PrettyScratch, i: Int) -> Float32:
    var j = i - 1
    while j >= 0:
        var cluster = scratch.clusters[j]
        if not cluster[3]:
            return cluster[1] + cluster[2]
        j -= 1
    return 0.0


def _pretty_paragraph(
    mut layout: BrokenParagraph,
    text: String,
    no_wrap_ranges: List[Tuple[Int, Int]],
    font_size: Float32,
    scale: Float32,
    max_width: Float32,
    start: Int,
    end: Int,
    cont_px: Float32,
    para: Int,
    mut scratch: PrettyScratch,
):
    var n = end - start + 1
    var first = max(n - MAX_LINES, 0)
    var window_start = start + first
    var window_len = n - first
    var first_line = get_line(layout, window_start)
    var last = get_line(layout, end)
    if not first_line or not last:
        return
    var last_range = last.value().text_range()
    var last_words_end = _trim_end_hws_start(text, last_range[1])
    var span_start = first_line.value().text_range()[0]
    var span_end = last_words_end
    if span_start > span_end:
        return
    line_breaks_into_scratch(text, span_start, span_end, no_wrap_ranges, scratch)
    _load_boxes(layout, scratch)
    if len(scratch.breaks) > 0 and len(scratch.boxes) > 0:
        build_box_forbid(text, scratch.boxes, scratch.box_forbid)
        filter_breaks_by_forbid(scratch.box_forbid, scratch.breaks)
    var last_words_start = last_range[0]
    for i in range(len(scratch.breaks)):
        if scratch.breaks[i] > last_words_start and scratch.breaks[i] < last_words_end:
            return

    scratch.clusters.clear()
    var x: Float32 = 0.0
    for line_idx in range(window_start, end + 1):
        var line_result = get_line(layout, line_idx)
        if not line_result:
            return
        var items = line_result.value().items()
        var item = items.next()
        while item:
            match item.value():
                case PositionedItem.GlyphRun(glyphs):
                    var clusters = glyphs.clusters()
                    var cluster = clusters.next()
                    while cluster:
                        var c = cluster.value()
                        var advance = c.advance()
                        var range = c.text_range()
                        scratch.clusters.append(
                            (
                                range[0],
                                x,
                                advance,
                                c.is_space_or_nbsp() or c.is_hard_line_break(),
                            )
                        )
                        x += advance
                        cluster = clusters.next()
                case PositionedItem.InlineBox(box):
                    var info = _box_for_id(scratch, box.id)
                    if info and info.value().transparent_zero and not info.value().keep_with_prev and not info.value().keep_with_next:
                        pass
                    else:
                        var at = info.value().index if info else 0
                        scratch.clusters.append((at, x, box.width, False))
                        x += box.width
            item = items.next()

    scratch.cands.clear()
    scratch.cands.append(Candidate(span_start, 0.0, 0.0, 0.0))
    for bi in range(len(scratch.breaks)):
        var at = scratch.breaks[bi]
        var i = 0
        while i < len(scratch.clusters) and scratch.clusters[i][0] < at:
            i += 1
        if i >= len(scratch.clusters) or scratch.clusters[i][0] != at:
            continue
        scratch.cands.append(
            Candidate(at, scratch.clusters[i][1], _end_before(scratch, i), 0.0)
        )
    var end_x = _end_before(scratch, len(scratch.clusters))
    scratch.cands.append(Candidate(span_end, end_x, end_x, 0.0))
    if len(scratch.cands) < 5:
        return
    var orphan = len(scratch.cands) - 2
    scratch.cands[orphan].penalty += ORPHANS_PENALTY
    var width = max_width / scale
    var cont_indent = cont_px / scale
    var first_indent = cont_indent
    if first == 0:
        first_indent = first_line.value().metrics().indent / scale
    if first_indent >= width or cont_indent >= width:
        return
    var fit = width + EPSILON
    var line_penalty = width * font_size * 4.0
    var chosen = optimal(
        scratch.cands,
        fit,
        first_indent,
        cont_indent,
        line_penalty,
        window_len,
        scratch.scores,
    )
    if not chosen:
        return
    var same = True
    for k in range(window_len - 1):
        var line_result = get_line(layout, window_start + 1 + k)
        if not line_result or scratch.cands[chosen.value()[k]].at != line_result.value().text_range()[0]:
            same = False
            break
    if same:
        return
    var from_idx = 0
    for k in range(window_len - 1):
        var b = chosen.value()[k]
        var room = (
            scratch.cands[b].if_break - scratch.cands[from_idx].no_break
        ) * scale + 0.5
        scratch.out.append(((para, first + k), room))
        from_idx = b


def with_caps(
    mut layout: BrokenParagraph,
    text: String,
    no_wrap_ranges: List[Tuple[Int, Int]],
    font_size: Float32,
    scale: Float32,
    max_width: Float32,
    mut scratch: PrettyScratch,
) -> List[Tuple[Tuple[Int, Int], Float32]]:
    scratch.clear()
    var line_count = len(layout.lines)
    if line_count < 2:
        return List[Tuple[Tuple[Int, Int], Float32]]()
    var normalized = List[Tuple[Int, Int]]()
    var ranges = List[Tuple[Int, Int]]()
    if not is_normalized_no_wrap(no_wrap_ranges):
        normalize_no_wrap_into(no_wrap_ranges, normalized)
        for i in range(len(normalized)):
            ranges.append(normalized[i])
    else:
        for i in range(len(no_wrap_ranges)):
            ranges.append(no_wrap_ranges[i])
    var para = 0
    var start = 0
    while start < line_count:
        var end = _paragraph_end(layout, start)
        var cont = _eligible_cont_px(layout, text, start, end, max_width)
        if cont:
            _pretty_paragraph(
                layout,
                text,
                ranges,
                font_size,
                scale,
                max_width,
                start,
                end,
                cont.value(),
                para,
                scratch,
            )
        para += 1
        start = end + 1
    var out = List[Tuple[Tuple[Int, Int], Float32]]()
    for i in range(len(scratch.out)):
        out.append(scratch.out[i])
    return out^
