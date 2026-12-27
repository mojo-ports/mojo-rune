# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative, linear-time CommonMark and GFM inline parser."""

from rune_markdown.md_delim import (
    NONE,
    DelimStack,
    DelimTagNode,
    Tok,
    TokKind,
    flanking_flags,
)
from rune_markdown.md_entities import decode_entity
from rune_markdown.md_inemit import emit_tokens
from rune_markdown.md_links import (
    extract_footnote_label,
    is_valid_raw_label,
    parse_inline_link,
    parse_link_label,
)
from rune_markdown.md_scan import BacktickIndex, FailCache, scan_autolink, scan_inline_html, scan_math
from rune_markdown.md_segmap import SegMap
from rune_markdown.md_types import (
    ENABLE_FOOTNOTES,
    ENABLE_MATH,
    ENABLE_SMART_PUNCTUATION,
    ENABLE_STRIKETHROUGH,
    Event,
    EventKind,
    LinkType,
    Options,
    ReferenceDefinitions,
    SpanLine,
    TableCellSlice,
    TagKind,
    ev_start,
)
from rune_markdown.md_line import split_lines
from rune_markdown.md_util import (
    find_byte2,
    is_space_or_tab,
    is_ascii_punct,
    normalize_label_into,
    push_cp,
    sub,
)


def default_ref_budget(length: Int) -> Int:
    return max(length * 16, 65536)


struct InlineCtx(Movable):
    var options: Options
    var ref_budget: Int

    def __init__(out self, options: Options, ref_budget: Int):
        self.options = options
        self.ref_budget = ref_budget


@fieldwise_init
struct BracketEntry(Copyable, ImplicitlyCopyable):
    var id: Int
    var tok_idx: Int
    var delim_bottom: Int
    var buf_start: Int
    var buf_end: Int
    var is_image: Bool


struct Scratch(Movable):
    var toks: List[Tok]
    var start_tags: List[Event]
    var strings: List[String]
    var delim_tags: List[DelimTagNode]
    var delims: DelimStack
    var brackets: List[BracketEntry]
    var label_buf: String
    var backticks: BacktickIndex
    var cache: FailCache
    var next_bracket_id: Int
    var min_valid_link_id: Int

    def __init__(out self):
        self.toks = List[Tok]()
        self.start_tags = List[Event]()
        self.strings = List[String]()
        self.delim_tags = List[DelimTagNode]()
        self.delims = DelimStack()
        self.brackets = List[BracketEntry]()
        self.label_buf = String()
        self.backticks = BacktickIndex()
        self.cache = FailCache()
        self.next_bracket_id = 1
        self.min_valid_link_id = 0


    def reset(mut self):
        """Clears every buffer for the next span while keeping allocated capacity."""
        self.toks.clear()
        self.start_tags.clear()
        self.strings.clear()
        self.delim_tags.clear()
        self.delims.clear()
        self.brackets.clear()
        self.label_buf = String()
        self.backticks.clear()
        self.cache = FailCache()
        self.next_bracket_id = 1
        self.min_valid_link_id = 0


def _flush_text(mut toks: List[Tok], start: Int, end: Int):
    if start < end:
        toks.append(Tok(TokKind.Text, start, end))


def _trim_trailing_spaces(mut toks: List[Tok], bytes: List[UInt8]) -> Int:
    if len(toks) == 0 or toks[len(toks) - 1].kind != TokKind.Text:
        return 0
    var last = len(toks) - 1
    var spaces = 0
    while toks[last].a_end > toks[last].a_start and bytes[toks[last].a_end - 1] == 32:
        toks[last].a_end -= 1
        spaces += 1
    if toks[last].a_start == toks[last].a_end:
        _ = toks.pop()
    return spaces


def _has_pad(b: List[UInt8]) -> Bool:
    var n = len(b)
    if n < 2 or b[0] != 32 or b[n - 1] != 32:
        return False
    for k in range(n):
        if b[k] != 32:
            return True
    return False


def _normalize_code_span(segs: SegMap, start0: Int, end0: Int) -> String:
    var start = start0
    var end = end0
    var raw = List[UInt8]()
    for k in range(start, end):
        raw.append(segs.buf[k])
    var first = find_byte2(raw, 10, 0, 0, len(raw))
    if first < 0:
        if _has_pad(raw):
            start += 1
            end -= 1
        return segs.to_cow(start, end)
    var out = List[UInt8]()
    for k in range(len(raw)):
        var b = raw[k]
        if b == 10:
            out.append(32)
        elif b == 0:
            out.append(0xEF)
            out.append(0xBF)
            out.append(0xBD)
        else:
            out.append(b)
    if _has_pad(out):
        _ = out.pop()
        _ = out.pop(0)
    return String(unsafe_from_utf8=Span(out))


struct Matched(Copyable, Movable):
    var ok: Bool
    var link_type: LinkType
    var dest: String
    var title: String
    var id: String
    var end_pos: Int

    def __init__(out self):
        self.ok = False
        self.link_type = LinkType.Inline
        self.dest = String()
        self.title = String()
        self.id = String()
        self.end_pos = 0


def _resolve_ref(
    mut ctx: InlineCtx, refdefs: ReferenceDefinitions, key: String, mut m: Matched
) -> Bool:
    var r = refdefs.get_normalized(key)
    if not r:
        return False
    ref d = refdefs.defs[r.value()]
    var cost = d.dest_owned + d.title_owned
    if cost > ctx.ref_budget:
        return False
    ctx.ref_budget -= cost
    m.dest = d.dest.copy()
    m.title = d.title.copy()
    return True


def _handle_close_bracket(
    segs: SegMap,
    end: Int,
    close_pos: Int,
    mut ctx: InlineCtx,
    refdefs: ReferenceDefinitions,
    footnotes: Dict[String, Int],
    mut sc: Scratch,
) -> Int:
    if len(sc.brackets) == 0:
        sc.toks.append(Tok(TokKind.Text, close_pos, close_pos + 1))
        return close_pos + 1
    var bracket = sc.brackets.pop()
    if (not bracket.is_image) and bracket.id < sc.min_valid_link_id:
        sc.toks.append(Tok(TokKind.Text, close_pos, close_pos + 1))
        return close_pos + 1

    ref buf = segs.buf
    var after = close_pos + 1

    if (
        (not bracket.is_image)
        and ctx.options.contains(ENABLE_FOOTNOTES)
        and len(footnotes) > 0
        and not (after < end and buf[after] == 40)
    ):
        var fl = extract_footnote_label(buf, bracket.buf_end, close_pos)
        if fl.ok and normalize_label_into(buf, fl.start, fl.end, sc.label_buf) and sc.label_buf in footnotes:
            var cow = segs.to_cow(bracket.buf_end + 1, close_pos)
            var rng = segs.span(bracket.buf_start, after)
            var idx = len(sc.strings)
            sc.strings.append(cow^)
            var t = Tok(TokKind.FootnoteRef, rng[0], rng[1])
            t.idx = idx
            sc.toks[bracket.tok_idx] = t^
            while len(sc.toks) > bracket.tok_idx + 1:
                _ = sc.toks.pop()
            sc.delims.remove_above(bracket.delim_bottom)
            return after

    var m = Matched()
    if after < end and buf[after] == 40:
        var pl = parse_inline_link(buf, after, end, sc.cache)
        if pl.ok:
            m.ok = True
            m.link_type = LinkType.Inline
            m.dest = segs.unescape_to_cow(pl.dest_start, pl.dest_end)
            if pl.has_title:
                m.title = segs.unescape_to_cow(pl.title_start, pl.title_end)
            m.end_pos = pl.end

    if (not m.ok) and not refdefs.is_empty():
        var try_shortcut = True
        if after < end and buf[after] == 91:
            var ll = parse_link_label(buf, after, end, sc.cache)
            if ll.ok:
                try_shortcut = False
                if ll.inner_start == ll.inner_end:
                    if is_valid_raw_label(buf, bracket.buf_end, close_pos) and normalize_label_into(
                        buf, bracket.buf_end, close_pos, sc.label_buf
                    ):
                        var key = sc.label_buf.copy()
                        if _resolve_ref(ctx, refdefs, key, m):
                            m.ok = True
                            m.link_type = LinkType.Collapsed
                            m.id = segs.to_cow(bracket.buf_end, close_pos)
                            m.end_pos = ll.total_end
                else:
                    if normalize_label_into(buf, ll.inner_start, ll.inner_end, sc.label_buf):
                        var key = sc.label_buf.copy()
                        if _resolve_ref(ctx, refdefs, key, m):
                            m.ok = True
                            m.link_type = LinkType.Reference
                            m.id = segs.to_cow(ll.inner_start, ll.inner_end)
                            m.end_pos = ll.total_end
        if (not m.ok) and try_shortcut:
            if is_valid_raw_label(buf, bracket.buf_end, close_pos) and normalize_label_into(
                buf, bracket.buf_end, close_pos, sc.label_buf
            ):
                var key = sc.label_buf.copy()
                if _resolve_ref(ctx, refdefs, key, m):
                    m.ok = True
                    m.link_type = LinkType.Shortcut
                    m.id = segs.to_cow(bracket.buf_end, close_pos)
                    m.end_pos = after

    if not m.ok:
        sc.toks.append(Tok(TokKind.Text, close_pos, after))
        return after

    sc.delims.process(sc.toks, sc.delim_tags, bracket.delim_bottom)
    sc.delims.remove_above(bracket.delim_bottom)
    var full = segs.span(bracket.buf_start, m.end_pos)
    var tagk = TagKind.Image if bracket.is_image else TagKind.Link
    var ev = ev_start(tagk, full[0], full[1])
    ev.link_type = m.link_type
    ev.text = m.dest.copy()
    ev.title = m.title.copy()
    ev.id = m.id.copy()
    var tag_idx = len(sc.start_tags)
    sc.start_tags.append(ev^)
    var st = Tok(TokKind.Start, full[0], full[1])
    st.idx = tag_idx
    st.r_start = bracket.buf_start
    st.r_end = bracket.buf_end
    sc.toks[bracket.tok_idx] = st^
    var et = Tok(TokKind.End, full[0], full[1])
    et.tag = tagk
    et.r_start = close_pos
    et.r_end = m.end_pos
    sc.toks.append(et^)
    if not bracket.is_image:
        sc.min_valid_link_id = sc.next_bracket_id
    return m.end_pos


def _push_string(mut sc: Scratch, var s: String) -> Int:
    var idx = len(sc.strings)
    sc.strings.append(s^)
    return idx


def parse_segmap(
    segs: SegMap,
    src: List[UInt8],
    mut ctx: InlineCtx,
    refdefs: ReferenceDefinitions,
    footnotes: Dict[String, Int],
    mut sc: Scratch,
    mut out: List[Event],
):
    ref bytes = segs.buf
    var end = len(bytes)
    while end > 0 and is_space_or_tab(bytes[end - 1]):
        end -= 1
    if end == 0:
        return

    var enable_strike = ctx.options.contains(ENABLE_STRIKETHROUGH)
    var enable_math = ctx.options.contains(ENABLE_MATH)
    var enable_smart = ctx.options.contains(ENABLE_SMART_PUNCTUATION)

    sc.reset()
    var text_start = 0
    var i = 0
    while i < end:
        var b = bytes[i]
        if b == 92:
            if i + 1 < end and bytes[i + 1] == 10:
                _flush_text(sc.toks, text_start, i)
                var sp = segs.span(i, i + 2)
                sc.toks.append(Tok(TokKind.HardBreak, sp[0], sp[1]))
                i += 2
                while i < end and is_space_or_tab(bytes[i]):
                    i += 1
                text_start = i
            elif i + 1 < end and is_ascii_punct(bytes[i + 1]):
                _flush_text(sc.toks, text_start, i)
                sc.toks.append(Tok(TokKind.RawText, i + 1, i + 2))
                i += 2
                text_start = i
            else:
                i += 1
        elif b == 10:
            _flush_text(sc.toks, text_start, i)
            var trailing = _trim_trailing_spaces(sc.toks, bytes)
            if trailing >= 2:
                var sp = segs.span(i - trailing, i + 1)
                sc.toks.append(Tok(TokKind.HardBreak, sp[0], sp[1]))
            else:
                var sp = segs.span(i, i + 1)
                sc.toks.append(Tok(TokKind.SoftBreak, sp[0], sp[1]))
            i += 1
            while i < end and is_space_or_tab(bytes[i]):
                i += 1
            text_start = i
        elif b == 96:
            _flush_text(sc.toks, text_start, i)
            var open_start = i
            while i < end and bytes[i] == 96:
                i += 1
            var run_len = i - open_start
            var cl = sc.backticks.find_close(bytes, end, i, run_len)
            if cl[0] >= 0:
                var code = _normalize_code_span(segs, i, cl[0])
                var idx = _push_string(sc, code^)
                var sp = segs.span(open_start, cl[1])
                var t = Tok(TokKind.Code, sp[0], sp[1])
                t.idx = idx
                sc.toks.append(t^)
                i = cl[1]
            else:
                sc.toks.append(Tok(TokKind.Text, open_start, i))
            text_start = i
        elif b == 42 or b == 95 or b == 126:
            if b == 126 and not enable_strike:
                i += 1
                continue
            var run_start = i
            while i < end and bytes[i] == b:
                i += 1
            var run_len = i - run_start
            if b == 126 and run_len > 2:
                continue
            var fl = flanking_flags(bytes, end, b, run_start, i)
            if (not fl[0]) and not fl[1]:
                continue
            _flush_text(sc.toks, text_start, run_start)
            var tok_idx = len(sc.toks)
            sc.toks.append(Tok(TokKind.Delim, run_start, i))
            sc.delims.push(tok_idx, b, run_len, fl[0], fl[1])
            text_start = i
        elif b == 33 and i + 1 < end and bytes[i + 1] == 91:
            _flush_text(sc.toks, text_start, i)
            var tok_idx = len(sc.toks)
            sc.toks.append(Tok(TokKind.Bracket, i, i + 2))
            var id = sc.next_bracket_id
            sc.next_bracket_id += 1
            sc.brackets.append(BracketEntry(id, tok_idx, sc.delims.tail, i, i + 2, True))
            i += 2
            text_start = i
        elif b == 91:
            _flush_text(sc.toks, text_start, i)
            var tok_idx = len(sc.toks)
            sc.toks.append(Tok(TokKind.Bracket, i, i + 1))
            var id = sc.next_bracket_id
            sc.next_bracket_id += 1
            sc.brackets.append(BracketEntry(id, tok_idx, sc.delims.tail, i, i + 1, False))
            i += 1
            text_start = i
        elif b == 93:
            _flush_text(sc.toks, text_start, i)
            i = _handle_close_bracket(segs, end, i, ctx, refdefs, footnotes, sc)
            text_start = i
        elif b == 60:
            var al = scan_autolink(bytes, end, i, sc.cache)
            if al.ok:
                _flush_text(sc.toks, text_start, i)
                var dest = segs.to_cow(al.inner_start, al.inner_end)
                var full = segs.span(i, al.total_end)
                var ev = ev_start(TagKind.Link, full[0], full[1])
                ev.link_type = al.link_type
                ev.text = dest^
                var tag_idx = len(sc.start_tags)
                sc.start_tags.append(ev^)
                var st = Tok(TokKind.Start, full[0], full[1])
                st.idx = tag_idx
                st.r_start = i
                st.r_end = al.inner_start
                sc.toks.append(st^)
                sc.toks.append(Tok(TokKind.RawText, al.inner_start, al.inner_end))
                var et = Tok(TokKind.End, full[0], full[1])
                et.tag = TagKind.Link
                et.r_start = al.inner_end
                et.r_end = al.total_end
                sc.toks.append(et^)
                sc.min_valid_link_id = sc.next_bracket_id
                i = al.total_end
                text_start = i
            else:
                var total_e = scan_inline_html(bytes, end, i, sc.cache)
                if total_e >= 0:
                    _flush_text(sc.toks, text_start, i)
                    var idx = _push_string(sc, segs.to_raw_cow(src, i, total_e))
                    var sp = segs.span(i, total_e)
                    var t = Tok(TokKind.InlineHtml, sp[0], sp[1])
                    t.idx = idx
                    sc.toks.append(t^)
                    i = total_e
                    text_start = i
                else:
                    i += 1
        elif b == 38:
            var r = decode_entity(bytes, i, end)
            if r.ok:
                _flush_text(sc.toks, text_start, i)
                var idx = _push_string(sc, r.value.copy())
                var sp = segs.span(i, i + r.length)
                var t = Tok(TokKind.TextOwned, sp[0], sp[1])
                t.idx = idx
                sc.toks.append(t^)
                i += r.length
                text_start = i
            else:
                i += 1
        elif b == 36 and enable_math:
            var ms = scan_math(bytes, i, end, sc.cache)
            if ms.ok:
                _flush_text(sc.toks, text_start, i)
                var idx = _push_string(sc, segs.to_cow(ms.inner_start, ms.inner_end))
                var sp = segs.span(i, ms.total_end)
                var t = Tok(TokKind.DisplayMath if ms.display else TokKind.InlineMath, sp[0], sp[1])
                t.idx = idx
                sc.toks.append(t^)
                i = ms.total_end
                text_start = i
            else:
                i += 1
        else:
            i += 1
    _flush_text(sc.toks, text_start, end)
    sc.delims.process(sc.toks, sc.delim_tags, NONE)
    emit_tokens(
        sc.toks,
        sc.start_tags,
        sc.strings,
        sc.delim_tags,
        segs,
        ctx.options.bare_autolinks(),
        enable_smart,
        out,
    )


def parse_lines_sc(
    src: List[UInt8],
    lines: List[SpanLine],
    mut ctx: InlineCtx,
    refdefs: ReferenceDefinitions,
    footnotes: Dict[String, Int],
    mut sc: Scratch,
    mut out: List[Event],
):
    """`parse_lines` with a caller-owned, reusable `Scratch` (the upstream `InlineScratch`)."""
    if len(lines) == 0:
        return
    var segs = SegMap.from_lines(src, lines)
    parse_segmap(segs, src, ctx, refdefs, footnotes, sc, out)


def parse_lines(
    src: List[UInt8],
    lines: List[SpanLine],
    mut ctx: InlineCtx,
    refdefs: ReferenceDefinitions,
    footnotes: Dict[String, Int],
    mut out: List[Event],
):
    """Parses inline content across one or more stripped source lines."""
    var sc = Scratch()
    parse_lines_sc(src, lines, ctx, refdefs, footnotes, sc, out)


def parse_table_cell_sc(
    src: List[UInt8],
    cell: TableCellSlice,
    mut ctx: InlineCtx,
    refdefs: ReferenceDefinitions,
    footnotes: Dict[String, Int],
    mut sc: Scratch,
    mut out: List[Event],
):
    if cell.start >= cell.end:
        return
    var segs = SegMap.from_table_cell(src, cell.start, cell.end, cell.has_escaped_pipe)
    parse_segmap(segs, src, ctx, refdefs, footnotes, sc, out)


def parse_table_cell(
    src: List[UInt8],
    cell: TableCellSlice,
    mut ctx: InlineCtx,
    refdefs: ReferenceDefinitions,
    footnotes: Dict[String, Int],
    mut out: List[Event],
):
    var sc = Scratch()
    parse_table_cell_sc(src, cell, ctx, refdefs, footnotes, sc, out)


def parse_inline(src: List[UInt8], options: Options, refdefs: ReferenceDefinitions) -> List[Event]:
    """Parses `src` purely as inline content (no block structure, no footnote definitions)."""
    var out = List[Event]()
    var raw = split_lines(src)
    if len(raw) == 0:
        return out^
    var lines = List[SpanLine]()
    for k in range(len(raw)):
        lines.append(SpanLine(raw[k].start, raw[k].content_end, raw[k].end))
    var footnotes = Dict[String, Int]()
    var ctx = InlineCtx(options, default_ref_budget(len(src)))
    parse_lines(src, lines, ctx, refdefs, footnotes, out)
    return out^
