# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/emit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative emission of the finalized block arena into events with exact source byte ranges."""

from rune_markdown.md_inlines import InlineCtx, Scratch, default_ref_budget, parse_lines_sc, parse_table_cell_sc
from rune_markdown.md_table import MAX_AUTOCOMPLETED_CELLS
from rune_markdown.md_tree import NONE, BlockParser, CodeLine, Node, NodeKind
from rune_markdown.md_types import (
    ENABLE_GFM,
    ENABLE_HEADING_ATTRIBUTES,
    ENABLE_TASKLISTS,
    NO_TABLE_CELL_PADDING,
    Event,
    EventKind,
    SpanLine,
    TagKind,
    ev_end,
    ev_start,
    ev_text,
)
from rune_markdown.md_util import (
    eq_ignore_ascii_case_lit,
    is_ascii_ws,
    is_space_or_tab,
    replace_nul,
    sub,
    trim_span,
    unescape_and_decode,
)


struct Frame(Copyable, Movable):
    var is_exit: Bool
    var id: Int
    var in_tight_item: Bool
    var first_in_item: Bool
    # Exit payload
    var tag: TagKind
    var level: Int
    var bq: Int
    var flag: Bool
    var start: Int
    var end: Int

    def __init__(out self):
        self.is_exit = False
        self.id = 0
        self.in_tight_item = False
        self.first_in_item = False
        self.tag = TagKind.Paragraph
        self.level = 0
        self.bq = 0
        self.flag = False
        self.start = 0
        self.end = 0


def _enter(id: Int, tight: Bool, first: Bool) -> Frame:
    var f = Frame()
    f.id = id
    f.in_tight_item = tight
    f.first_in_item = first
    return f^


def _exit(tag: TagKind, start: Int, end: Int) -> Frame:
    var f = Frame()
    f.is_exit = True
    f.tag = tag
    f.start = start
    f.end = end
    return f^


def _collect_children(arena: List[Node], first: Int) -> List[Int]:
    var out = List[Int]()
    var cur = first
    while cur != NONE:
        out.append(cur)
        cur = arena[cur].next_sibling
    return out^


def _emit_normalized_line(
    bytes: List[UInt8], start: Int, end: Int, nl_end: Int, kind: EventKind, mut out: List[Event]
):
    if nl_end > end and bytes[end] == 13:
        if start < end:
            out.append(ev_text(kind, replace_nul(bytes, start, end), start, end))
        var nl_start = end
        if nl_end == end + 2 and bytes[end + 1] == 10:
            nl_start = end + 1
        out.append(ev_text(kind, String("\n"), nl_start, nl_end))
    elif start < nl_end:
        out.append(ev_text(kind, replace_nul(bytes, start, nl_end), start, nl_end))


def _emit_code_line(bytes: List[UInt8], cl: CodeLine, mut out: List[Event]):
    if cl.virtual_spaces == 0:
        _emit_normalized_line(bytes, cl.start, cl.end, cl.nl_end, EventKind.Text, out)
        return
    var has_nl = cl.nl_end > cl.end
    var range_end = cl.nl_end if has_nl else cl.end
    var owned = String()
    for _ in range(cl.virtual_spaces):
        owned += " "
    owned += replace_nul(bytes, cl.start, cl.end)
    if has_nl:
        owned += "\n"
    out.append(ev_text(EventKind.Text, owned^, cl.start, range_end))


def _strip_task_marker(bytes: List[UInt8], mut lines: List[SpanLine]) -> Tuple[Bool, Bool]:
    """Returns `(found, checked)`; adjusts `lines`. The marker range is `s..s+3`."""
    if len(lines) == 0:
        return (False, False)
    var s = lines[0].start
    if lines[0].end < s + 3 or bytes[s] != 91 or bytes[s + 2] != 93:
        return (False, False)
    if lines[0].end > s + 3 and not is_ascii_ws(bytes[s + 3]):
        return (False, False)
    var checked: Bool
    if bytes[s + 1] == 32:
        checked = False
    elif bytes[s + 1] == 120 or bytes[s + 1] == 88:
        checked = True
    else:
        return (False, False)
    var after = s + 3
    while after < lines[0].end and is_ascii_ws(bytes[after]):
        after += 1
    lines[0].start = after
    if lines[0].start >= lines[0].end and len(lines) > 1:
        _drain_prefix(lines, 1)
    return (True, checked)


def _drain_prefix(mut lines: List[SpanLine], count: Int):
    var rest = List[SpanLine]()
    for k in range(count, len(lines)):
        rest.append(lines[k])
    lines = rest^


def _strip_blockquote_alert(bytes: List[UInt8], mut node: Node) -> Int:
    """Returns the alert kind (1..5) or 0."""
    if node.kind != NodeKind.Paragraph or len(node.lines) == 0:
        return 0
    var first = node.lines[0]
    var st = trim_span(bytes, first.start, first.end)
    var kind: Int
    if eq_ignore_ascii_case_lit(bytes, st[0], st[1], "[!note]"):
        kind = 1
    elif eq_ignore_ascii_case_lit(bytes, st[0], st[1], "[!tip]"):
        kind = 2
    elif eq_ignore_ascii_case_lit(bytes, st[0], st[1], "[!important]"):
        kind = 3
    elif eq_ignore_ascii_case_lit(bytes, st[0], st[1], "[!warning]"):
        kind = 4
    elif eq_ignore_ascii_case_lit(bytes, st[0], st[1], "[!caution]"):
        kind = 5
    else:
        return 0
    _drain_prefix(node.lines, 1)
    if len(node.lines) == 0:
        node.kind = NodeKind.Removed
    else:
        node.start = node.lines[0].start
    return kind


def _is_split_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def _strip_heading_attrs(bytes: List[UInt8], mut lines: List[SpanLine], mut ev: Event):
    if len(lines) == 0:
        return
    var last = lines[len(lines) - 1]
    var st = trim_span(bytes, last.start, last.end)
    var s = st[0]
    var e = st[1]
    if e <= s + 1 or bytes[e - 1] != 125:
        return
    var open = -1
    var k = e - 2
    while k >= s:
        if bytes[k] == 123:
            open = k
            break
        k -= 1
    if open < 0:
        return
    if open > s and not is_space_or_tab(bytes[open - 1]):
        return
    var has_id = False
    var id = String()
    var classes = List[String]()
    var keys = List[String]()
    var vals = List[String]()
    var has = List[Bool]()
    var p = open + 1
    var inner_end = e - 1
    while p < inner_end:
        while p < inner_end and _is_split_ws(bytes[p]):
            p += 1
        if p >= inner_end:
            break
        var q = p
        while q < inner_end and not _is_split_ws(bytes[q]):
            q += 1
        # token = bytes[p..q]
        if bytes[p] == 35:
            if q - p > 1:
                has_id = True
                id = sub(bytes, p + 1, q)
        elif bytes[p] == 46:
            if q - p > 1:
                classes.append(sub(bytes, p + 1, q))
        else:
            var eq = -1
            for z in range(p, q):
                if bytes[z] == 61:
                    eq = z
                    break
            if eq >= 0:
                if eq > p:
                    var vs = eq + 1
                    var ve = q
                    if ve - vs >= 2 and bytes[vs] == 34 and bytes[ve - 1] == 34:
                        vs += 1
                        ve -= 1
                    elif ve - vs >= 2 and bytes[vs] == 39 and bytes[ve - 1] == 39:
                        vs += 1
                        ve -= 1
                    keys.append(sub(bytes, p, eq))
                    vals.append(sub(bytes, vs, ve))
                    has.append(True)
            else:
                keys.append(sub(bytes, p, q))
                vals.append(String())
                has.append(False)
        p = q
    if (not has_id) and len(classes) == 0 and len(keys) == 0:
        return
    var ne = trim_span(bytes, s, open)
    if ne[1] == s:
        _ = lines.pop()
    else:
        lines[len(lines) - 1].end = ne[1]
    ev.flag = has_id
    ev.text = id^
    ev.classes = classes^
    ev.attr_keys = keys^
    ev.attr_vals = vals^
    ev.attr_has = has^


def emit(mut bp: BlockParser) -> List[Event]:
    """Walks the finalized block arena iteratively and emits all events."""
    var out = List[Event]()
    if len(bp.arena) <= 1:
        return out^
    ref bytes = bp.bytes
    var options = bp.options
    var ctx = InlineCtx(options, default_ref_budget(len(bytes)))
    var sc = Scratch()
    var autocompleted_cells = 0
    var stack = List[Frame]()
    stack.append(_enter(0, False, False))

    while len(stack) > 0:
        var frame = stack.pop()
        if frame.is_exit:
            var ev = ev_end(frame.tag, frame.start, frame.end)
            ev.level = frame.level
            ev.bq = frame.bq
            ev.flag = frame.flag
            out.append(ev^)
            continue
        var id = frame.id
        var rs = bp.arena[id].start
        var re = bp.arena[id].end
        var first_child = bp.arena[id].first_child
        var kind = bp.arena[id].kind
        if kind == NodeKind.Document:
            var children = _collect_children(bp.arena, first_child)
            for k in range(len(children) - 1, -1, -1):
                stack.append(_enter(children[k], False, False))
        elif kind == NodeKind.BlockQuote:
            var children = _collect_children(bp.arena, first_child)
            var alert = 0
            if options.contains(ENABLE_GFM):
                for k in range(len(children)):
                    if bp.arena[children[k]].kind != NodeKind.Removed:
                        alert = _strip_blockquote_alert(bytes, bp.arena[children[k]])
                        break
            var sev = ev_start(TagKind.BlockQuote, rs, re)
            sev.bq = alert
            out.append(sev^)
            var ex = _exit(TagKind.BlockQuote, rs, re)
            ex.bq = alert
            stack.append(ex^)
            for k in range(len(children) - 1, -1, -1):
                stack.append(_enter(children[k], False, False))
        elif kind == NodeKind.List:
            var ordered = bp.arena[id].ordered
            var tight = bp.arena[id].tight
            var sev = ev_start(TagKind.List, rs, re)
            sev.flag = ordered
            sev.level = bp.arena[id].list_start
            out.append(sev^)
            var ex = _exit(TagKind.List, rs, re)
            ex.flag = ordered
            stack.append(ex^)
            var children = _collect_children(bp.arena, first_child)
            for k in range(len(children) - 1, -1, -1):
                stack.append(_enter(children[k], tight, False))
        elif kind == NodeKind.Item:
            out.append(ev_start(TagKind.Item, rs, re))
            stack.append(_exit(TagKind.Item, rs, re))
            var children = _collect_children(bp.arena, first_child)
            var first_live = -1
            for k in range(len(children)):
                if bp.arena[children[k]].kind != NodeKind.Removed:
                    first_live = k
                    break
            for k in range(len(children) - 1, -1, -1):
                stack.append(_enter(children[k], frame.in_tight_item, k == first_live))
        elif kind == NodeKind.FootnoteDef:
            var sev = ev_start(TagKind.FootnoteDefinition, rs, re)
            sev.text = sub(bytes, bp.arena[id].label_start, bp.arena[id].label_end)
            out.append(sev^)
            stack.append(_exit(TagKind.FootnoteDefinition, rs, re))
            var children = _collect_children(bp.arena, first_child)
            for k in range(len(children) - 1, -1, -1):
                stack.append(_enter(children[k], False, False))
        elif kind == NodeKind.Heading:
            var lines = bp.arena[id].lines.copy()
            var level = bp.arena[id].level
            var sev = ev_start(TagKind.Heading, rs, re)
            sev.level = level
            if options.contains(ENABLE_HEADING_ATTRIBUTES):
                _strip_heading_attrs(bytes, lines, sev)
            out.append(sev^)
            parse_lines_sc(bytes, lines, ctx, bp.refdefs, bp.footnotes, sc, out)
            var eev = ev_end(TagKind.Heading, rs, re)
            eev.level = level
            out.append(eev^)
        elif kind == NodeKind.Paragraph:
            var lines = bp.arena[id].lines.copy()
            if len(lines) == 0:
                continue
            var task_found = False
            var task_checked = False
            var task_s = 0
            if frame.first_in_item and options.contains(ENABLE_TASKLISTS):
                task_s = lines[0].start
                var tr = _strip_task_marker(bytes, lines)
                task_found = tr[0]
                task_checked = tr[1]
            if not frame.in_tight_item:
                out.append(ev_start(TagKind.Paragraph, rs, re))
            if task_found:
                var tev = Event(EventKind.TaskListMarker, task_s, task_s + 3)
                tev.flag = task_checked
                out.append(tev^)
            var any_nonempty = False
            for k in range(len(lines)):
                if lines[k].start < lines[k].end:
                    any_nonempty = True
                    break
            if any_nonempty:
                parse_lines_sc(bytes, lines, ctx, bp.refdefs, bp.footnotes, sc, out)
            if not frame.in_tight_item:
                out.append(ev_end(TagKind.Paragraph, rs, re))
        elif kind == NodeKind.CodeBlock:
            var sev = ev_start(TagKind.CodeBlock, rs, re)
            sev.flag = bp.arena[id].fenced
            if bp.arena[id].fenced:
                sev.text = unescape_and_decode(bytes, bp.arena[id].info_start, bp.arena[id].info_end)
            out.append(sev^)
            for k in range(len(bp.arena[id].code_lines)):
                _emit_code_line(bytes, bp.arena[id].code_lines[k], out)
            out.append(ev_end(TagKind.CodeBlock, rs, re))
        elif kind == NodeKind.HtmlBlock:
            out.append(ev_start(TagKind.HtmlBlock, rs, re))
            for k in range(len(bp.arena[id].lines)):
                var line = bp.arena[id].lines[k]
                _emit_normalized_line(bytes, line.start, line.end, line.nl_end, EventKind.Html, out)
            out.append(ev_end(TagKind.HtmlBlock, rs, re))
        elif kind == NodeKind.ThematicBreak:
            out.append(Event(EventKind.Rule, rs, re))
        elif kind == NodeKind.Table:
            ref table = bp.tables[bp.arena[id].table]
            var ncols = len(table.alignments)
            var tev = ev_start(TagKind.Table, rs, re)
            tev.aligns = table.alignments.copy()
            out.append(tev^)
            out.append(ev_start(TagKind.TableHead, table.header_start, table.header_end_off))
            var hc = min(table.header_end, ncols)
            for k in range(hc):
                var cell = table.cells[k]
                out.append(ev_start(TagKind.TableCell, cell.raw_start, cell.raw_end))
                parse_table_cell_sc(bytes, cell, ctx, bp.refdefs, bp.footnotes, sc, out)
                out.append(ev_end(TagKind.TableCell, cell.raw_start, cell.raw_end))
            out.append(ev_end(TagKind.TableHead, table.header_start, table.header_end_off))
            var cell_start = table.header_end
            for r in range(len(table.rows)):
                var row = table.rows[r]
                out.append(ev_start(TagKind.TableRow, row.start, row.end))
                var col = 0
                var upto = min(row.cell_end, cell_start + ncols)
                for k in range(cell_start, upto):
                    var cell = table.cells[k]
                    col += 1
                    out.append(ev_start(TagKind.TableCell, cell.raw_start, cell.raw_end))
                    parse_table_cell_sc(bytes, cell, ctx, bp.refdefs, bp.footnotes, sc, out)
                    out.append(ev_end(TagKind.TableCell, cell.raw_start, cell.raw_end))
                cell_start = row.cell_end
                if not options.contains(NO_TABLE_CELL_PADDING):
                    while col < ncols and autocompleted_cells < MAX_AUTOCOMPLETED_CELLS:
                        autocompleted_cells += 1
                        col += 1
                        out.append(ev_start(TagKind.TableCell, row.end, row.end))
                        out.append(ev_end(TagKind.TableCell, row.end, row.end))
                out.append(ev_end(TagKind.TableRow, row.start, row.end))
            out.append(ev_end(TagKind.Table, rs, re))
    return out^
