# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/align.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Line-local bidi fixes, trailing whitespace, and horizontal alignment."""

from std.collections import List
from rune_justify.lib import Ending, Mode, Options, Paragraph
from rune_justify.solve import SolveScratch, solve_with_scratch
from rune_text.engine.breaker.mod import LineExtra, LineRecord, PendingItem, VisualItem
from rune_text.engine.shaped.mod import L1Class, LogicalItem, ShapedParagraph
from rune_text.engine.breaker.step import KeepPrevCursor, _has_zero_keep_next_in, _is_horizontal_ws
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import (
    Alignment,
    AlignmentOptions,
    BidiLevel,
    BreakReason,
    InlineBoxKind,
)


comptime TOTAL_FIT_MAX_WORD_CAP: Int = 1024
comptime TOTAL_FIT_MAX_CELL_CAP: Int = 4096


@fieldwise_init
struct FitLine(Copyable, ImplicitlyCopyable, Equatable):
    var cap: Float32
    var width: Float32


struct TotalFitConfig(Movable):
    var base_narrowing: Float32
    var no_wrap_ranges: List[Tuple[Int, Int]]
    var options: Options

    def __init__(out self, base_narrowing: Float32, var no_wrap_ranges: List[Tuple[Int, Int]]):
        self.base_narrowing = base_narrowing
        self.no_wrap_ranges = no_wrap_ranges^
        self.options = Options()
        self.options.stretch = 0.6
        self.options.shrink = 0.25
        self.options.mode = Mode.Balanced
        self.options.tracking = 0.0
        self.options.compression_penalty = 2.0
        self.options.emergency_stretch = 0.15
        self.options.hanging = 0.0
        self.options.opening = 0.0
        self.options.protrusion = 0.0
        self.options.adjacent_penalty = 100.0
        self.options.last_line = 0.33
        self.options.ending = Ending.Soft
        self.options.widow_penalty = 300.0
        self.options.lines = None


struct TotalFitScratch(Movable):
    var paragraph: Paragraph
    var solve: SolveScratch
    var word: Optional[Tuple[Float64, Float64, Int]]
    var gap_width: Float64
    var gap_count: Int
    var natural_space: Optional[Float64]
    var no_wrap_ranges: List[Tuple[Int, Int]]
    var no_wrap_idx: Int
    var no_wrap_last_at: Int

    def __init__(out self):
        self.paragraph = Paragraph()
        self.solve = SolveScratch()
        self.word = None
        self.gap_width = 0.0
        self.gap_count = 0
        self.natural_space = None
        self.no_wrap_ranges = List[Tuple[Int, Int]]()
        self.no_wrap_idx = 0
        self.no_wrap_last_at = 0

    def clear(mut self):
        self.paragraph.clear(1.0)
        self.paragraph.shrink_to(TOTAL_FIT_MAX_WORD_CAP)
        self.solve.clear()
        self.solve.shrink_to(TOTAL_FIT_MAX_CELL_CAP, TOTAL_FIT_MAX_WORD_CAP)
        self.word = None
        self.gap_width = 0.0
        self.gap_count = 0
        self.natural_space = None
        self.no_wrap_ranges = List[Tuple[Int, Int]]()
        self.no_wrap_idx = 0
        self.no_wrap_last_at = 0

    def reset(mut self):
        self.paragraph.clear(1.0)
        self.word = None
        self.gap_width = 0.0
        self.gap_count = 0
        self.natural_space = None
        self.no_wrap_idx = 0
        self.no_wrap_last_at = 0

    def prepare_no_wrap(mut self, ranges: List[Tuple[Int, Int]]):
        self.no_wrap_ranges.clear()
        for range in ranges:
            if range[0] + 1 >= range[1]:
                continue
            var idx = len(self.no_wrap_ranges)
            self.no_wrap_ranges.append(range)
            while idx > 0 and self.no_wrap_ranges[idx][0] < self.no_wrap_ranges[idx - 1][0]:
                var prev = self.no_wrap_ranges[idx - 1]
                self.no_wrap_ranges[idx - 1] = self.no_wrap_ranges[idx]
                self.no_wrap_ranges[idx] = prev
                idx -= 1
        if len(self.no_wrap_ranges) < 2:
            return
        var merged = List[Tuple[Int, Int]]()
        var current = self.no_wrap_ranges[0]
        for idx in range(1, len(self.no_wrap_ranges)):
            var next = self.no_wrap_ranges[idx]
            if next[0] < current[1]:
                current = (current[0], max(current[1], next[1]))
            else:
                merged.append(current)
                current = next
        merged.append(current)
        self.no_wrap_ranges = merged^

    def contains_no_wrap_space(mut self, at: Int) -> Bool:
        if at < self.no_wrap_last_at:
            self.no_wrap_idx = 0
        self.no_wrap_last_at = at
        while (
            self.no_wrap_idx < len(self.no_wrap_ranges)
            and self.no_wrap_ranges[self.no_wrap_idx][1] <= at + 1
        ):
            self.no_wrap_idx += 1
        if self.no_wrap_idx >= len(self.no_wrap_ranges):
            return False
        var range = self.no_wrap_ranges[self.no_wrap_idx]
        return range[0] <= at and at + 1 < range[1]

    def ink(mut self, advance: Float32):
        self.flush_gap()
        var word = (Float64(0.0), Float64(0.0), 0)
        if self.word:
            word = self.word.value()
        word[0] += Float64(advance)
        word[1] += 1.0
        self.word = Optional[Tuple[Float64, Float64, Int]](word)

    def space(mut self, advance: Float32, breaks: Bool, base: Float32):
        var natural = Float64(advance - base)
        if breaks and self.word:
            self.flush_word()
            if not self.natural_space:
                self.natural_space = Optional[Float64](natural)
            self.gap_width += natural
            self.gap_count += 1
        elif not breaks or self.gap_count == 0:
            self.flush_gap()
            var word = (Float64(0.0), Float64(0.0), 0)
            if self.word:
                word = self.word.value()
            word[0] += natural
            word[1] += 1.0
            word[2] += 1
            self.word = Optional[Tuple[Float64, Float64, Int]](word)
        else:
            self.gap_width += natural
            self.gap_count += 1

    def flush_word(mut self):
        if self.word:
            var word = self.word.value()
            self.paragraph.push_word(word[0], word[1], word[2])
            self.word = None

    def flush_gap(mut self):
        if self.gap_count > 0:
            self.paragraph.push_gap(self.gap_width, self.gap_count)
            self.gap_width = 0.0
            self.gap_count = 0

    def finish(
        mut self,
        para_idx: Int,
        base: Float32,
        options: Options,
        first_room: Optional[Float32],
        rest_room: Optional[Float32],
        mut out: List[Tuple[Tuple[Int, Int], FitLine]],
    ):
        if self.gap_count > 0:
            if self.word or self.paragraph.is_empty():
                var word = (Float64(0.0), Float64(0.0), 0)
                if self.word:
                    word = self.word.value()
                word[0] += self.gap_width
                word[2] += self.gap_count
                self.word = Optional[Tuple[Float64, Float64, Int]](word)
            self.gap_width = 0.0
            self.gap_count = 0
        self.flush_word()
        if self.paragraph.is_empty():
            self.reset()
            return
        var space = Float64(1.0)
        if self.natural_space:
            space = max(self.natural_space.value(), 0.01)
        self.paragraph.set_space(space)
        if not first_room or not rest_room:
            self.push_fallback(para_idx, base, out)
            self.reset()
            return
        var measure: List[Float64] = [
            Float64(max(first_room.value(), 1.0)), Float64(max(rest_room.value(), 1.0))
        ]
        var result = solve_with_scratch(self.paragraph, measure, options, self.solve)
        if result.is_ok():
            for line_idx in range(len(result.layout.lines)):
                var line = result.layout.lines[line_idx]
                self.push_line(
                    para_idx, line_idx, line.start, line.end, line.word_spacing, base, out
                )
        else:
            self.push_fallback(para_idx, base, out)
        self.reset()

    def push_fallback(mut self, para_idx: Int, base: Float32, mut out: List[Tuple[Tuple[Int, Int], FitLine]]):
        self.push_line(para_idx, 0, 0, self.paragraph.len(), 0.0, base, out)

    def push_line(
        self,
        para_idx: Int,
        line_idx: Int,
        start: Int,
        end: Int,
        spacing: Float64,
        base: Float32,
        mut out: List[Tuple[Tuple[Int, Int], FitLine]],
    ):
        var natural = self.paragraph.natural(start, end)
        var opportunities = self.paragraph.get_opportunities(start, end)
        var cap = Float32(natural + opportunities * Float64(base)) + 0.5
        var width = Float32(natural + opportunities * spacing)
        out.append(((para_idx, line_idx), FitLine(cap, width)))


def plan_total_fit_vec(
    shaped: ShapedParagraph,
    text: StringSpan,
    cfg: TotalFitConfig,
    max_width: Optional[Float32],
    first_indent: Float32,
    hanging_indent: Float32,
    mut scratch: TotalFitScratch,
) -> List[Tuple[Tuple[Int, Int], FitLine]]:
    var out = List[Tuple[Tuple[Int, Int], FitLine]]()
    if shaped.logical_item_count() == 0:
        return out^
    scratch.reset()
    scratch.prepare_no_wrap(cfg.no_wrap_ranges)
    var para_idx = 0
    var glue_next = False
    var keep_prev = KeepPrevCursor(shaped)
    var has_zero_keep_next = False
    for shaped_box in shaped.inline_boxes:
        var box = shaped_box.inline_box
        if box.is_transparent_overlay() and box.keep_with_next:
            has_zero_keep_next = True
            break
    var bytes = text.as_bytes()
    for item_pos in range(shaped.logical_item_count()):
        match shaped.logical_item(item_pos):
            case LogicalItem.InlineBox(box_idx):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if box.kind == InlineBoxKind.OutOfFlow or box.is_transparent_overlay():
                    continue
                scratch.ink(box.width)
                if box.keep_with_next:
                    glue_next = True
                elif not box.transparent_break:
                    glue_next = False
            case LogicalItem.TextRun(run_idx):
                var run = shaped.runs[Int(run_idx)]
                var cluster_idx = Int(run.cluster_start)
                var run_end = Int(run.cluster_end)
                while cluster_idx < run_end:
                    var atom_end = cluster_idx + 1
                    while atom_end < run_end and shaped.clusters[atom_end].is_ligature_cont():
                        atom_end += 1
                    var cluster = shaped.clusters[cluster_idx]
                    var advance = shaped.atom_raw_advance(cluster_idx, atom_end)
                    if cluster.is_hard_line_break():
                        var first_room: Optional[Float32] = None
                        var rest_room: Optional[Float32] = None
                        if max_width:
                            var first_line_indent = first_indent if para_idx == 0 else Float32(0.0)
                            first_room = Optional[Float32](max(max_width.value() - first_line_indent, 1.0))
                            rest_room = Optional[Float32](max(max_width.value() - hanging_indent, 1.0))
                        scratch.finish(
                            para_idx, cfg.base_narrowing, cfg.options, first_room, rest_room, out
                        )
                        para_idx += 1
                        glue_next = False
                    elif cluster.is_space_or_nbsp():
                        var byte_range = shaped.cluster_byte_range(cluster_idx)
                        if has_zero_keep_next and _has_zero_keep_next_in(
                            shaped, Int(byte_range[0]), Int(byte_range[1])
                        ):
                            glue_next = True
                        var at = Int(byte_range[0])
                        var ascii_space = at >= 0 and at < len(bytes) and bytes[at] == UInt8(32)
                        var no_wrap = scratch.contains_no_wrap_space(at)
                        var breaks = (
                            not glue_next and ascii_space and not no_wrap
                            and not keep_prev.at(shaped, UInt32(item_pos), UInt32(atom_end))
                        )
                        scratch.space(advance, breaks, cfg.base_narrowing)
                    elif _is_horizontal_ws(cluster.whitespace()):
                        if has_zero_keep_next:
                            var byte_range = shaped.cluster_byte_range(cluster_idx)
                            if _has_zero_keep_next_in(
                                shaped, Int(byte_range[0]), Int(byte_range[1])
                            ):
                                glue_next = True
                        scratch.ink(advance)
                    else:
                        scratch.ink(advance)
                        glue_next = False
                    cluster_idx = atom_end
    var first_room: Optional[Float32] = None
    var rest_room: Optional[Float32] = None
    if max_width:
        var first_line_indent = first_indent if para_idx == 0 else Float32(0.0)
        first_room = Optional[Float32](max(max_width.value() - first_line_indent, 1.0))
        rest_room = Optional[Float32](max(max_width.value() - hanging_indent, 1.0))
    scratch.finish(para_idx, cfg.base_narrowing, cfg.options, first_room, rest_room, out)
    return out^


# Focused 47.2 extension: Rune's pinned layout/justify.rs accepts `room(para, first)` and
# BreakSpec can return distinct widths for each paragraph. The older 50.12 helper above only
# models one uniform width plus one global first/hanging indent. Keep that API for its callers;
# this overload receives the resolved room pair for every source paragraph explicitly.
def plan_total_fit_vec_with_rooms(
    shaped: ShapedParagraph,
    text: StringSpan,
    cfg: TotalFitConfig,
    rooms: List[Tuple[Optional[Float32], Optional[Float32]]],
    mut scratch: TotalFitScratch,
) -> List[Tuple[Tuple[Int, Int], FitLine]]:
    var out = List[Tuple[Tuple[Int, Int], FitLine]]()
    if shaped.logical_item_count() == 0:
        return out^
    scratch.reset()
    scratch.prepare_no_wrap(cfg.no_wrap_ranges)
    var para_idx = 0
    var glue_next = False
    var keep_prev = KeepPrevCursor(shaped)
    var has_zero_keep_next = False
    for shaped_box in shaped.inline_boxes:
        var box = shaped_box.inline_box
        if box.is_transparent_overlay() and box.keep_with_next:
            has_zero_keep_next = True
            break
    var bytes = text.as_bytes()
    for item_pos in range(shaped.logical_item_count()):
        match shaped.logical_item(item_pos):
            case LogicalItem.InlineBox(box_idx):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if box.kind == InlineBoxKind.OutOfFlow or box.is_transparent_overlay():
                    continue
                scratch.ink(box.width)
                if box.keep_with_next:
                    glue_next = True
                elif not box.transparent_break:
                    glue_next = False
            case LogicalItem.TextRun(run_idx):
                var run = shaped.runs[Int(run_idx)]
                var cluster_idx = Int(run.cluster_start)
                var run_end = Int(run.cluster_end)
                while cluster_idx < run_end:
                    var atom_end = cluster_idx + 1
                    while atom_end < run_end and shaped.clusters[atom_end].is_ligature_cont():
                        atom_end += 1
                    var cluster = shaped.clusters[cluster_idx]
                    var advance = shaped.atom_raw_advance(cluster_idx, atom_end)
                    if cluster.is_hard_line_break():
                        var room = (Optional[Float32](), Optional[Float32]())
                        if para_idx < len(rooms):
                            room = rooms[para_idx]
                        scratch.finish(
                            para_idx, cfg.base_narrowing, cfg.options,
                            room[0], room[1], out,
                        )
                        para_idx += 1
                        glue_next = False
                    elif cluster.is_space_or_nbsp():
                        var byte_range = shaped.cluster_byte_range(cluster_idx)
                        if has_zero_keep_next and _has_zero_keep_next_in(
                            shaped, Int(byte_range[0]), Int(byte_range[1])
                        ):
                            glue_next = True
                        var at = Int(byte_range[0])
                        var ascii_space = at >= 0 and at < len(bytes) and bytes[at] == UInt8(32)
                        var no_wrap = scratch.contains_no_wrap_space(at)
                        var breaks = (
                            not glue_next and ascii_space and not no_wrap
                            and not keep_prev.at(shaped, UInt32(item_pos), UInt32(atom_end))
                        )
                        scratch.space(advance, breaks, cfg.base_narrowing)
                    elif _is_horizontal_ws(cluster.whitespace()):
                        if has_zero_keep_next:
                            var byte_range = shaped.cluster_byte_range(cluster_idx)
                            if _has_zero_keep_next_in(
                                shaped, Int(byte_range[0]), Int(byte_range[1])
                            ):
                                glue_next = True
                        scratch.ink(advance)
                    else:
                        scratch.ink(advance)
                        glue_next = False
                    cluster_idx = atom_end
    var final_room = (Optional[Float32](), Optional[Float32]())
    if para_idx < len(rooms):
        final_room = rooms[para_idx]
    scratch.finish(
        para_idx, cfg.base_narrowing, cfg.options,
        final_room[0], final_room[1], out,
    )
    return out^


struct IsolateCursor(Movable):
    var next_event: Int
    var depth: Int
    var visits: Int

    def __init__(out self):
        self.next_event = 0
        self.depth = 0
        self.visits = 0

    def has_unclosed(mut self, events: List[Tuple[UInt32, Int8]], items: List[PendingItem]) -> Bool:
        if len(events) == 0:
            return False
        var last_cluster = UInt32(0)
        var has_text = False
        for item in items:
            match item:
                case PendingItem.Text(_, _, cluster_end, _):
                    last_cluster = max(last_cluster, cluster_end)
                    has_text = True
                case _:
                    pass
        if not has_text:
            return False
        if self.next_event > 0 and events[self.next_event - 1][0] >= last_cluster:
            self.next_event = 0
            self.depth = 0
        while self.next_event < len(events) and events[self.next_event][0] < last_cluster:
            self.visits += 1
            if events[self.next_event][1] > 0:
                self.depth += 1
            elif self.depth > 0:
                self.depth -= 1
            self.next_event += 1
        return self.depth > 0


def _has_nonzero(items: List[PendingItem]) -> Bool:
    for item in items:
        match item:
            case PendingItem.Text(_, _, _, level) | PendingItem.Box(_, _, level, _):
                if level.to_u8() != 0:
                    return True
    return False


def apply_line_l1(
    shaped: ShapedParagraph,
    mut items: List[PendingItem],
    para_level: BidiLevel,
    is_wrapped: Bool,
    mut isolate_cursor: IsolateCursor,
) -> Bool:
    if is_wrapped and isolate_cursor.has_unclosed(shaped.isolate_events, items):
        return _has_nonzero(items)
    var has_nonzero = _has_nonzero(items)
    if para_level.to_u8() == 0 and not has_nonzero:
        return False
    var committed = -1
    var split_cluster = UInt32(0)
    for i in range(len(items) - 1, -1, -1):
        match items[i]:
            case PendingItem.Box(box_idx, _, _, _):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if box.transparent_break and box.width == 0.0:
                    continue
                break
            case PendingItem.Text(_, cluster_start, cluster_end, _):
                var cur = cluster_end
                var stopped_on_other = False
                while cur > cluster_start:
                    var prev = cur - 1
                    var class_ = shaped.l1_class(Int(prev))
                    if class_ == L1Class.Resettable:
                        committed = i
                        split_cluster = prev
                        cur = prev
                    elif class_ == L1Class.X9Transparent:
                        cur = prev
                    else:
                        stopped_on_other = True
                        break
                if stopped_on_other:
                    break
    if committed >= 0:
        for i in range(committed + 1, len(items)):
            var item = items[i]
            match item:
                case PendingItem.Text(run_idx, cluster_start, cluster_end, _):
                    items[i] = PendingItem.Text(run_idx, cluster_start, cluster_end, para_level)
                case PendingItem.Box(box_idx, span_id, _, width):
                    var box = shaped.inline_boxes[Int(box_idx)].inline_box
                    if box.transparent_break and box.width == 0.0:
                        items[i] = PendingItem.Box(box_idx, span_id, para_level, width)
        var committed_item = items[committed]
        match committed_item:
            case PendingItem.Text(run_idx, cluster_start, cluster_end, level):
                if level != para_level:
                    if split_cluster == cluster_start:
                        items[committed] = PendingItem.Text(
                            run_idx, cluster_start, cluster_end, para_level
                        )
                    else:
                        items[committed] = PendingItem.Text(
                            run_idx, cluster_start, split_cluster, level
                        )
                        items.insert(
                            committed + 1,
                            PendingItem.Text(run_idx, split_cluster, cluster_end, para_level),
                        )
            case _:
                pass
    has_nonzero = _has_nonzero(items)
    return has_nonzero


def slice_advance(shaped: ShapedParagraph, start: Int, end: Int) -> Float32:
    if not shaped.rare or len(shaped.rare.value().ligature_advances) == 0:
        var total = Float32(0.0)
        for ci in range(start, end):
            total += shaped.clusters[ci].advance
        return total
    var total = Float32(0.0)
    var ci = start
    var total_clusters = len(shaped.clusters)
    while ci < end:
        if shaped.clusters[ci].is_ligature_cont():
            total += shaped.clusters[ci].advance
            ci += 1
            continue
        var atom_end = ci + 1
        while atom_end < total_clusters and shaped.clusters[atom_end].is_ligature_cont():
            atom_end += 1
        if atom_end <= end:
            total += shaped.atom_raw_advance(ci, atom_end)
            ci = atom_end
        else:
            for i in range(ci, end):
                total += shaped.clusters[i].advance
            ci = end
    return total


def compute_hanging_whitespace(
    shaped: ShapedParagraph,
    items: List[PendingItem],
    para_level: BidiLevel,
    overflow: Float32,
) -> Tuple[Float32, UInt32, UInt32]:
    var hanging = Float32(0.0)
    var justify_end = UInt32(0xFFFF_FFFF)
    var hanging_gaps = UInt32(0)
    var in_cond_suffix = True
    var cond_advance = Float32(0.0)
    var has_cond_advance = False
    for item_idx in range(len(items) - 1, -1, -1):
        match items[item_idx]:
            case PendingItem.Box(box_idx, _, _, _):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if box.transparent_break and box.width == 0.0:
                    continue
                break
            case PendingItem.Text(run_idx, cluster_start, cluster_end, level):
                if level != para_level:
                    break
                var ci = cluster_end
                while ci > cluster_start:
                    var atom_end = ci
                    ci -= 1
                    while ci > cluster_start and shaped.clusters[Int(ci)].is_ligature_cont():
                        ci -= 1
                    var whitespace = shaped.clusters[Int(ci)].whitespace()
                    var hangs = (
                        whitespace == Whitespace.Space or whitespace == Whitespace.Tab
                        or whitespace == Whitespace.IdeographicSpace
                        or whitespace == Whitespace.OtherSpaceSeparator
                        or whitespace == Whitespace.Newline
                    )
                    if not hangs:
                        return (hanging, justify_end, hanging_gaps)
                    var advance = shaped.atom_raw_advance(Int(ci), Int(atom_end))
                    if in_cond_suffix and whitespace != Whitespace.Newline:
                        var style_idx = shaped.cluster_style_index(Int(run_idx), Int(ci))
                        if shaped.span_preserve_ws(style_idx):
                            cond_advance += advance
                            has_cond_advance = True
                        else:
                            in_cond_suffix = False
                            if has_cond_advance and (cond_advance <= 0.0 or cond_advance > overflow):
                                return (hanging, justify_end, hanging_gaps)
                    hanging += advance
                    justify_end = ci
                    if whitespace.is_space_or_nbsp():
                        hanging_gaps += 1
    if has_cond_advance:
        var retained = min(cond_advance, overflow)
        if retained < 0.0:
            retained = 0.0
        hanging -= cond_advance - retained
    return (hanging, justify_end, hanging_gaps)


def align_lines(
    shaped: ShapedParagraph,
    mut lines: List[LineRecord],
    mut line_extras: List[LineExtra],
    default_line_width: Float32,
    alignment: Alignment,
    options: AlignmentOptions,
):
    if (
        (alignment == Alignment.Start or alignment == Alignment.Left)
        and not options.last_line_alignment
        and not shaped.base_level.is_rtl()
        and len(shaped.para_base_levels) == 0
        and len(line_extras) == 0
    ):
        return
    for line_idx in range(len(lines)):
        var line = lines[line_idx]
        var is_rtl = shaped.paragraph_level_at_byte(line.byte_start).is_rtl()
        var extra_pos = line.extra_pos(UInt32(line_idx), line_extras)
        var indent = Float32(0.0)
        var hanging = Float32(0.0)
        var line_width = default_line_width
        var num_gaps = UInt32(0)
        if extra_pos:
            var extra = line_extras[extra_pos.value()]
            indent = extra.indent
            hanging = extra.hanging_advance
            line_width = extra.inline_max_coord - extra.inline_min_coord
            num_gaps = extra.num_justify_gaps
        var offset = -hanging if is_rtl else indent
        var justify_per_gap = Float32(0.0)
        var free_space = line_width - indent - line.advance + hanging
        if not options.align_when_overflowing and free_space <= 0.0:
            if is_rtl:
                offset += free_space
        else:
            var is_last = line.break_reason() == BreakReason.NoBreak or line.break_reason() == BreakReason.Explicit
            var line_align = alignment
            if is_last:
                if options.last_line_alignment:
                    line_align = options.last_line_alignment.value()
                elif alignment == Alignment.Justify:
                    line_align = Alignment.Start
            if line_align == Alignment.Right or (line_align == Alignment.Start and is_rtl) or (
                line_align == Alignment.End and not is_rtl
            ):
                offset += free_space
            elif line_align == Alignment.Center:
                offset += free_space * 0.5
            elif line_align == Alignment.Justify and free_space > 0.0:
                if num_gaps == 0:
                    if is_rtl:
                        offset += free_space
                else:
                    justify_per_gap = free_space / Float32(num_gaps)
        if extra_pos:
            line_extras[extra_pos.value()].offset = offset
            line_extras[extra_pos.value()].justify_per_gap = justify_per_gap
        elif offset != 0.0 or justify_per_gap != 0.0:
            var extra = LineExtra(
                UInt32(line_idx), offset, 0.0, 0.0, 0.0, default_line_width,
                line.top, line.bottom, line.bottom - line.top, justify_per_gap,
                0xFFFF_FFFF, 0,
            )
            var idx = len(line_extras)
            line_extras.append(extra)
            lines[line_idx].set_extra_index(idx)
