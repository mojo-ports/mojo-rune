# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/inlines/emit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inline token emission with bounded nesting depth and optional GFM bare-URL autolinking."""

from rune_markdown.md_delim import DelimTagNode, Tok, TokKind, NONE
from rune_markdown.md_scan import BareUrlCache, find_bare_url_lead, scan_bare_url
from rune_markdown.md_segmap import SegMap
from rune_markdown.md_types import (
    Event,
    EventKind,
    LinkType,
    MAX_NESTING_DEPTH,
    TagKind,
    ev_end,
    ev_start,
    ev_text,
)
from rune_markdown.md_util import find_byte2, push_cp, replace_nul


def _cp_str(cp: UInt32) -> String:
    var s = String()
    push_cp(s, cp)
    return s^


struct Emitter(Movable):
    var bare_autolinks: Bool
    var smart_punctuation: Bool
    var open_kept: List[Bool]
    var depth: Int
    var link_depth: Int
    var url_cache: BareUrlCache
    var has_pending: Bool
    var pending_start: Int
    var pending_end: Int
    var out: List[Event]

    def __init__(out self, bare_autolinks: Bool, smart_punctuation: Bool):
        self.bare_autolinks = bare_autolinks
        self.smart_punctuation = smart_punctuation
        self.open_kept = List[Bool]()
        self.depth = 0
        self.link_depth = 0
        self.url_cache = BareUrlCache()
        self.has_pending = False
        self.pending_start = 0
        self.pending_end = 0
        self.out = List[Event]()

    def autolink_active(self) -> Bool:
        return self.bare_autolinks and self.link_depth == 0 and self.depth < MAX_NESTING_DEPTH

    def flush(mut self, segs: SegMap):
        if self.has_pending:
            self.has_pending = False
            var autolink = self.autolink_active()
            emit_plain(
                segs,
                self.pending_start,
                self.pending_end,
                autolink,
                self.smart_punctuation,
                self.url_cache,
                self.out,
            )

    def push_lit(mut self, segs: SegMap, start: Int, end: Int):
        if start >= end:
            return
        if self.autolink_active() or self.smart_punctuation:
            if self.has_pending and self.pending_end == start:
                self.pending_end = end
                return
            self.flush(segs)
            self.has_pending = True
            self.pending_start = start
            self.pending_end = end
        else:
            self.flush(segs)
            segs.emit_text(start, end, self.out)

    def emit_raw(mut self, segs: SegMap, var ev: Event):
        self.flush(segs)
        self.out.append(ev^)


def emit_tokens(
    mut toks: List[Tok],
    mut start_tags: List[Event],
    mut strings: List[String],
    delim_tags: List[DelimTagNode],
    segs: SegMap,
    bare_autolinks: Bool,
    smart_punctuation: Bool,
    mut out: List[Event],
):
    """Emits resolved inline tokens, enforcing MAX_NESTING_DEPTH by flattening deeper wrappers."""
    var em = Emitter(bare_autolinks, smart_punctuation)
    for ti in range(len(toks)):
        ref tok = toks[ti]
        var kind = tok.kind
        if kind == TokKind.Text:
            em.push_lit(segs, tok.a_start, tok.a_end)
        elif kind == TokKind.RawText:
            em.flush(segs)
            segs.emit_text(tok.a_start, tok.a_end, em.out)
        elif kind == TokKind.TextOwned:
            em.emit_raw(segs, ev_text(EventKind.Text, strings[tok.idx].copy(), tok.a_start, tok.a_end))
        elif kind == TokKind.Code:
            em.emit_raw(segs, ev_text(EventKind.Code, strings[tok.idx].copy(), tok.a_start, tok.a_end))
        elif kind == TokKind.InlineMath:
            em.emit_raw(segs, ev_text(EventKind.InlineMath, strings[tok.idx].copy(), tok.a_start, tok.a_end))
        elif kind == TokKind.DisplayMath:
            em.emit_raw(segs, ev_text(EventKind.DisplayMath, strings[tok.idx].copy(), tok.a_start, tok.a_end))
        elif kind == TokKind.InlineHtml:
            em.emit_raw(segs, ev_text(EventKind.InlineHtml, strings[tok.idx].copy(), tok.a_start, tok.a_end))
        elif kind == TokKind.FootnoteRef:
            em.emit_raw(
                segs, ev_text(EventKind.FootnoteReference, strings[tok.idx].copy(), tok.a_start, tok.a_end)
            )
        elif kind == TokKind.SoftBreak:
            em.emit_raw(segs, Event(EventKind.SoftBreak, tok.a_start, tok.a_end))
        elif kind == TokKind.HardBreak:
            em.emit_raw(segs, Event(EventKind.HardBreak, tok.a_start, tok.a_end))
        elif kind == TokKind.Bracket:
            em.push_lit(segs, tok.a_start, tok.a_end)
        elif kind == TokKind.Start:
            if em.depth < MAX_NESTING_DEPTH:
                em.flush(segs)
                var ev = start_tags[tok.idx].copy()
                ev.start = tok.a_start
                ev.end = tok.a_end
                if ev.tag == TagKind.Link:
                    em.link_depth += 1
                em.out.append(ev^)
                em.depth += 1
                em.open_kept.append(True)
            else:
                em.push_lit(segs, tok.r_start, tok.r_end)
                em.open_kept.append(False)
        elif kind == TokKind.End:
            var kept = False
            if len(em.open_kept) > 0:
                kept = em.open_kept.pop()
            if kept:
                em.flush(segs)
                if tok.tag == TagKind.Link:
                    em.link_depth = max(em.link_depth - 1, 0)
                em.depth = max(em.depth - 1, 0)
                em.out.append(ev_end(tok.tag, tok.a_start, tok.a_end))
            else:
                em.push_lit(segs, tok.r_start, tok.r_end)
        else:
            # Delim
            var it = tok.before_head
            while it != NONE:
                var dt_end = delim_tags[it].end
                var dt_fs = delim_tags[it].full_start
                var dt_fe = delim_tags[it].full_end
                var dt_ds = delim_tags[it].delim_start
                var dt_de = delim_tags[it].delim_end
                it = delim_tags[it].next
                var kept = False
                if len(em.open_kept) > 0:
                    kept = em.open_kept.pop()
                if kept:
                    em.flush(segs)
                    em.depth = max(em.depth - 1, 0)
                    var sp = segs.span(dt_fs, dt_fe)
                    em.out.append(ev_end(dt_end, sp[0], sp[1]))
                else:
                    em.push_lit(segs, dt_ds, dt_de)
            em.push_lit(segs, tok.a_start, tok.a_end)
            it = tok.after_head
            while it != NONE:
                var dt_end = delim_tags[it].end
                var dt_fs = delim_tags[it].full_start
                var dt_fe = delim_tags[it].full_end
                var dt_ds = delim_tags[it].delim_start
                var dt_de = delim_tags[it].delim_end
                it = delim_tags[it].next
                if em.depth < MAX_NESTING_DEPTH:
                    em.flush(segs)
                    var sp = segs.span(dt_fs, dt_fe)
                    em.out.append(ev_start(dt_end, sp[0], sp[1]))
                    em.depth += 1
                    em.open_kept.append(True)
                else:
                    em.push_lit(segs, dt_ds, dt_de)
                    em.open_kept.append(False)
    em.flush(segs)
    toks.clear()
    start_tags.clear()
    strings.clear()
    for k in range(len(em.out)):
        out.append(em.out[k].copy())


def emit_plain(
    segs: SegMap,
    start: Int,
    end: Int,
    autolink: Bool,
    smart_punctuation: Bool,
    mut url_cache: BareUrlCache,
    mut out: List[Event],
):
    if (not autolink) or start >= end:
        emit_text_segment(segs, start, end, smart_punctuation, out)
        return
    var cursor = start
    var i = start
    while True:
        var rel = find_bare_url_lead(segs.buf, i, end)
        if rel < 0:
            break
        i = rel
        var u = scan_bare_url(segs.buf, i, end, url_cache)
        if u.ok:
            emit_text_segment(segs, cursor, i, smart_punctuation, out)
            var range = segs.span(i, u.url_end)
            var dest: String
            if u.prepend_http:
                dest = String("http://")
                dest += replace_nul(segs.buf, i, u.url_end)
            else:
                dest = segs.to_cow(i, u.url_end)
            var ev = ev_start(TagKind.Link, range[0], range[1])
            ev.link_type = LinkType.Autolink
            ev.text = dest^
            out.append(ev^)
            segs.emit_text(i, u.url_end, out)
            out.append(ev_end(TagKind.Link, range[0], range[1]))
            i = u.url_end
            cursor = i
        else:
            i += 1
    emit_text_segment(segs, cursor, end, smart_punctuation, out)


def emit_text_segment(segs: SegMap, start: Int, end: Int, smart_punctuation: Bool, mut out: List[Event]):
    if (not smart_punctuation) or start >= end:
        segs.emit_text(start, end, out)
        return
    ref bytes = segs.buf
    var cursor = start
    var i = start
    while True:
        var r = find_byte2(bytes, 46, 45, i, end)
        if r < 0:
            break
        i = r
        if bytes[i] == 46 and i + 2 < end and bytes[i + 1] == 46 and bytes[i + 2] == 46:
            segs.emit_text(cursor, i, out)
            var sp = segs.span(i, i + 3)
            out.append(ev_text(EventKind.Text, _cp_str(0x2026), sp[0], sp[1]))
            i += 3
            cursor = i
        elif bytes[i] == 45 and i + 1 < end and bytes[i + 1] == 45:
            segs.emit_text(cursor, i, out)
            var run_start = i
            while i < end and bytes[i] == 45:
                i += 1
            emit_dash_run(segs, run_start, i, out)
            cursor = i
        else:
            i += 1
    segs.emit_text(cursor, end, out)


def emit_dash_run(segs: SegMap, start: Int, end: Int, mut out: List[Event]):
    var count = end - start
    var em_count: Int
    var en_count: Int
    if count % 3 == 0:
        em_count = count // 3
        en_count = 0
    elif count % 2 == 0:
        em_count = 0
        en_count = count // 2
    elif count % 3 == 2:
        em_count = (count - 2) // 3
        en_count = 1
    else:
        em_count = (count - 4) // 3
        en_count = 2
    var pos = start
    for _ in range(em_count):
        var sp = segs.span(pos, pos + 3)
        out.append(ev_text(EventKind.Text, _cp_str(0x2014), sp[0], sp[1]))
        pos += 3
    for _ in range(en_count):
        var sp = segs.span(pos, pos + 2)
        out.append(ev_text(EventKind.Text, _cp_str(0x2013), sp[0], sp[1]))
        pos += 2
