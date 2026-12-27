# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative, bounded-depth CommonMark and GFM block parser (line processing, no event emission)."""

from rune_markdown.md_html import match_start as html_match_start, matches_end as html_matches_end
from rune_markdown.md_line import (
    Cursor,
    RawLine,
    match_atx_heading,
    match_blockquote,
    match_code_fence_close,
    match_code_fence_open,
    match_footnote_def,
    match_list_marker,
    match_setext_underline,
    match_thematic_break,
    split_lines,
)
from rune_markdown.md_refdef import RD_WAIT, can_retry_refdefs, extract_refdefs
from rune_markdown.md_table import parse_delimiter_row, split_table_row_into
from rune_markdown.md_tree import (
    NONE,
    BlockParser,
    CodeLine,
    Node,
    NodeKind,
    OpenKind,
    TableNode,
    TableRow,
)
from rune_markdown.md_types import (
    Alignment,
    ENABLE_FOOTNOTES,
    ENABLE_TABLES,
    Options,
    SpanLine,
    TABLES_INTERRUPT_PARAGRAPH,
)
from rune_markdown.md_util import normalize_label, sub


def _truncate_open(mut bp: BlockParser, n: Int):
    while len(bp.open) > n:
        _ = bp.open.pop()


def scan_blocks(var bytes: List[UInt8], options: Options, max_block_depth: Int, collect_cells: Bool) -> BlockParser:
    var bp = BlockParser(bytes^, options, max_block_depth, collect_cells)
    var lines = split_lines(bp.bytes)
    for k in range(len(lines)):
        process_line(bp, lines[k])
    return bp^


def root_table_rows(
    var bytes: List[UInt8], options: Options, max_block_depth: Int
) -> List[Tuple[Int, Int]]:
    """Byte ranges of body rows in top-level GFM tables, in source order."""
    var result = List[Tuple[Int, Int]]()
    if options.contains(ENABLE_TABLES):
        var bp = scan_blocks(bytes^, options, max_block_depth, False)
        var nxt = bp.arena[0].first_child
        while nxt != NONE:
            var id = nxt
            if bp.arena[id].kind == NodeKind.Table:
                ref table = bp.tables[bp.arena[id].table]
                for r in range(len(table.rows)):
                    result.append((table.rows[r].start, table.rows[r].end))
            nxt = bp.arena[id].next_sibling
    return result^


def _push_code_line(mut bp: BlockParser, id: Int, cl: CodeLine):
    bp.arena[id].code_lines.append(cl)


def process_line(mut bp: BlockParser, raw: RawLine):
    var cursor = Cursor.from_line(raw)
    var last_matched = 0

    # Phase 1: match currently open container and leaf blocks from root downward.
    var idx = 1
    while idx < len(bp.open):
        var id = bp.open[idx]
        var ok = bp.open_kind(id)
        if ok == OpenKind.BlockQuote:
            var nx = match_blockquote(bp.bytes, cursor)
            if not nx:
                break
            cursor = nx.value()
            last_matched = idx
        elif ok == OpenKind.List:
            last_matched = idx
        elif ok == OpenKind.Item:
            var padding = bp.arena[id].padding
            if cursor.is_blank(bp.bytes):
                if bp.arena[id].first_child == NONE:
                    break
                last_matched = idx
            elif cursor.indent(bp.bytes) >= padding:
                _ = cursor.skip_spaces_up_to(bp.bytes, padding)
                last_matched = idx
            else:
                break
        elif ok == OpenKind.FootnoteDef:
            if cursor.is_blank(bp.bytes):
                last_matched = idx
            elif cursor.indent(bp.bytes) >= 4:
                _ = cursor.skip_spaces_up_to(bp.bytes, 4)
                last_matched = idx
            else:
                break
        elif ok == OpenKind.FencedCode:
            bp.clear_open_blank()
            if match_code_fence_close(bp.bytes, cursor, bp.arena[id].fence_char, bp.arena[id].fence_len):
                bp.arena[id].end = raw.end
                _truncate_open(bp, idx)
                bp.close_node(id)
                bp.extend_open_ends(raw.end)
            else:
                _ = cursor.skip_spaces_up_to(bp.bytes, bp.arena[id].fence_indent)
                var cl = CodeLine(cursor.pos, raw.content_end, raw.end, cursor.virtual_spaces())
                _push_code_line(bp, id, cl)
                bp.extend_open_ends(raw.end)
            return
        elif ok == OpenKind.IndentedCode:
            var is_blank = cursor.is_blank(bp.bytes)
            if is_blank:
                if cursor.indent(bp.bytes) >= 4:
                    _ = cursor.skip_spaces_up_to(bp.bytes, 4)
                else:
                    cursor.skip_all_spaces(bp.bytes)
            elif cursor.indent(bp.bytes) >= 4:
                _ = cursor.skip_spaces_up_to(bp.bytes, 4)
            else:
                break
            var cl = CodeLine(cursor.pos, raw.content_end, raw.end, cursor.virtual_spaces())
            _push_code_line(bp, id, cl)
            if is_blank:
                bp.arena[id].last_line_blank = True
                bp.mark_ancestors_blank(idx)
            else:
                bp.clear_open_blank()
                bp.extend_open_ends(raw.end)
            return
        elif ok == OpenKind.Html:
            var kind = bp.arena[id].html_kind
            if (kind == 6 or kind == 7) and cursor.is_blank(bp.bytes):
                break
            bp.clear_open_blank()
            var sl = SpanLine(cursor.pos, raw.content_end, raw.end)
            var closes = html_matches_end(kind, bp.bytes, cursor.pos, raw.content_end)
            bp.arena[id].lines.append(sl)
            bp.extend_open_ends(raw.end)
            if closes:
                bp.arena[id].end = raw.end
                _truncate_open(bp, idx)
                bp.close_node(id)
            return
        else:
            # ParaOrTable | Other: stop `last_matched` at the enclosing container parent.
            break
        idx += 1

    var tip = bp.open[len(bp.open) - 1]
    var tip_is_leaf = bp.arena[tip].kind == NodeKind.Paragraph or bp.arena[tip].kind == NodeKind.Table
    var all_matched = last_matched + 1 == len(bp.open) - (1 if tip_is_leaf else 0)
    var maybe_lazy = (not all_matched) and bp.arena[tip].kind == NodeKind.Paragraph
    var opened_new = False

    # Phase 2: open new container or leaf blocks while non-blank.
    while not cursor.is_blank(bp.bytes):
        var in_para = bp.arena[tip].kind == NodeKind.Paragraph
        var in_table = bp.arena[tip].kind == NodeKind.Table
        var indent = cursor.indent(bp.bytes)

        if indent >= 4:
            if (not in_para) and (not in_table) and (not maybe_lazy):
                open_indented_code(bp, raw, last_matched, cursor)
                return
            break

        var depth = bp.container_depth(last_matched)
        var can_open = depth < bp.max_block_depth

        if can_open:
            var nq = match_blockquote(bp.bytes, cursor)
            if nq:
                bp.close_unmatched(last_matched, False)
                var parent = bp.open[len(bp.open) - 1]
                var c0 = cursor
                c0.skip_all_spaces(bp.bytes)
                var id = bp.add_child(parent, Node(NodeKind.BlockQuote, c0.pos, raw.end))
                bp.open.append(id)
                last_matched = len(bp.open) - 1
                all_matched = True
                maybe_lazy = False
                tip = id
                opened_new = True
                cursor = nq.value()
                continue

        var atx = match_atx_heading(bp.bytes, cursor, raw.end)
        if atx.ok:
            bp.close_unmatched(last_matched, False)
            var parent = bp.open[len(bp.open) - 1]
            var n = Node(NodeKind.Heading, atx.hash_start, raw.end)
            n.level = atx.level
            n.lines.append(atx.line)
            _ = bp.add_child(parent, n^)
            bp.clear_open_blank()
            bp.extend_open_ends(raw.end)
            return

        var fence = match_code_fence_open(bp.bytes, cursor)
        if fence.ok:
            bp.close_unmatched(last_matched, False)
            var parent = bp.open[len(bp.open) - 1]
            var n = Node(NodeKind.CodeBlock, fence.fence_start, raw.end)
            n.fenced = True
            n.fence_char = fence.ch
            n.fence_len = fence.length
            n.fence_indent = fence.indent
            n.info_start = fence.info_start
            n.info_end = fence.info_end
            var id = bp.add_child(parent, n^)
            bp.open.append(id)
            bp.clear_open_blank()
            bp.extend_open_ends(raw.end)
            return

        var trimmed_c = cursor
        trimmed_c.skip_all_spaces(bp.bytes)
        var hk = html_match_start(bp.bytes, trimmed_c.pos, raw.content_end, (not in_para) and (not in_table))
        if hk != 0:
            bp.close_unmatched(last_matched, False)
            var parent = bp.open[len(bp.open) - 1]
            var sl = SpanLine(cursor.pos, raw.content_end, raw.end)
            var closes = html_matches_end(hk, bp.bytes, cursor.pos, raw.content_end)
            var n = Node(NodeKind.HtmlBlock, cursor.pos, raw.end)
            n.html_kind = hk
            n.lines.append(sl)
            var id = bp.add_child(parent, n^)
            if not closes:
                bp.open.append(id)
            bp.clear_open_blank()
            bp.extend_open_ends(raw.end)
            return

        if all_matched and in_para:
            var level = match_setext_underline(bp.bytes, cursor)
            if level != 0:
                var lines = bp.arena[tip].lines.copy()
                var st = bp.arena[tip].refdef_state
                extract_refdefs(bp.bytes, lines, bp.refdefs, st, True)
                bp.arena[tip].refdef_state = st
                if len(lines) > 0:
                    bp.arena[tip].start = lines[0].start
                    bp.arena[tip].end = raw.end
                    bp.arena[tip].kind = NodeKind.Heading
                    bp.arena[tip].level = level
                    bp.arena[tip].lines = lines^
                    _ = bp.open.pop()
                    bp.clear_open_blank()
                    bp.extend_open_ends(raw.end)
                    return
                bp.arena[tip].kind = NodeKind.Removed
                bp.arena[tip].lines = lines^
                _ = bp.open.pop()
                last_matched = len(bp.open) - 1
                tip = bp.open[last_matched]

        if all_matched and bp.options.contains(ENABLE_TABLES):
            var allow_interrupt = bp.options.contains(TABLES_INTERRUPT_PARAGRAPH)
            var can_upgrade_table = False
            if bp.arena[tip].kind == NodeKind.Paragraph:
                var nlines = len(bp.arena[tip].lines)
                if nlines == 1:
                    can_upgrade_table = True
                elif allow_interrupt and bp.arena[tip].last_line_table_header and nlines > 1:
                    can_upgrade_table = True
                else:
                    var lines2 = bp.arena[tip].lines.copy()
                    var st2 = bp.arena[tip].refdef_state
                    can_upgrade_table = can_retry_refdefs(bp.bytes, lines2, st2)
                    bp.arena[tip].refdef_state = st2
            if can_upgrade_table:
                var dr = parse_delimiter_row(bp.bytes, trimmed_c.pos, raw.content_end)
                if dr.ok:
                    var res = try_upgrade_table(bp, tip, dr.aligns.copy(), raw.end)
                    if res == 0:
                        return
                    elif res == 1:
                        _ = bp.open.pop()
                        last_matched = len(bp.open) - 1
                        tip = bp.open[last_matched]

        if match_thematic_break(bp.bytes, cursor):
            bp.close_unmatched(last_matched, False)
            var parent = bp.open[len(bp.open) - 1]
            _ = bp.add_child(parent, Node(NodeKind.ThematicBreak, trimmed_c.pos, raw.end))
            bp.clear_open_blank()
            bp.extend_open_ends(raw.end)
            return

        if can_open:
            var next_item = try_open_list_item(
                bp, raw.end, cursor, last_matched, depth, bp.arena[tip].kind == NodeKind.Paragraph
            )
            if next_item:
                last_matched = len(bp.open) - 1
                all_matched = True
                maybe_lazy = False
                tip = bp.open[last_matched]
                opened_new = True
                cursor = next_item.value()
                continue

            if bp.options.contains(ENABLE_FOOTNOTES):
                var fm = match_footnote_def(bp.bytes, cursor)
                if fm.ok:
                    bp.close_unmatched(last_matched, False)
                    var parent = bp.open[len(bp.open) - 1]
                    var norm = normalize_label(bp.bytes, fm.label_start, fm.label_end)
                    if norm:
                        bp.footnotes[norm.take()] = 1
                    var n = Node(NodeKind.FootnoteDef, fm.def_start, raw.end)
                    n.label_start = fm.label_start
                    n.label_end = fm.label_end
                    var id = bp.add_child(parent, n^)
                    bp.open.append(id)
                    last_matched = len(bp.open) - 1
                    all_matched = True
                    maybe_lazy = False
                    tip = id
                    opened_new = True
                    cursor = fm.next
                    continue

        break

    # Phase 3: consume the remainder of the line.
    if cursor.is_blank(bp.bytes):
        var has_closed_tip = last_matched + 1 < len(bp.open)
        var closed_tip = bp.open[len(bp.open) - 1]
        bp.close_unmatched(last_matched, True)
        if not opened_new:
            if has_closed_tip:
                bp.arena[closed_tip].last_line_blank = True
            var keep_upto = min(last_matched + 1, len(bp.open))
            var last_child = bp.arena[bp.open[keep_upto - 1]].last_child
            if last_child != NONE:
                bp.arena[last_child].last_line_blank = True
            bp.mark_ancestors_blank(keep_upto)
        return

    var tip_kind = bp.arena[tip].kind
    var continue_leaf = (not opened_new) and (
        maybe_lazy or (all_matched and (tip_kind == NodeKind.Paragraph or tip_kind == NodeKind.Table))
    )
    if continue_leaf:
        var can_be_table_header = all_matched and cursor.indent(bp.bytes) < 4
        var collect_cells = bp.collect_cells
        cursor.skip_all_spaces(bp.bytes)
        if tip_kind == NodeKind.Paragraph:
            bp.arena[tip].lines.append(SpanLine(cursor.pos, raw.content_end, raw.end))
            bp.arena[tip].last_line_table_header = can_be_table_header
        elif tip_kind == NodeKind.Table:
            var ti = bp.arena[tip].table
            var cell_end = 0
            if collect_cells:
                var ncols = len(bp.tables[ti].alignments)
                _ = split_table_row_into(
                    bp.bytes, cursor.pos, raw.content_end, ncols, bp.tables[ti].cells, True
                )
                cell_end = len(bp.tables[ti].cells)
            bp.tables[ti].rows.append(TableRow(cursor.pos, raw.content_end, cell_end))
        bp.clear_open_blank()
        bp.extend_open_ends(raw.end)
        return

    bp.close_unmatched(last_matched, False)
    var top = bp.open[len(bp.open) - 1]
    cursor.skip_all_spaces(bp.bytes)
    var pn = Node(NodeKind.Paragraph, cursor.pos, raw.end)
    pn.lines.append(SpanLine(cursor.pos, raw.content_end, raw.end))
    var pid = bp.add_child(top, pn^)
    bp.open.append(pid)
    bp.clear_open_blank()
    bp.extend_open_ends(raw.end)


def open_indented_code(mut bp: BlockParser, raw: RawLine, last_matched: Int, mut cursor: Cursor):
    bp.close_unmatched(last_matched, False)
    var parent = bp.open[len(bp.open) - 1]
    var start = cursor.pos
    _ = cursor.skip_spaces_up_to(bp.bytes, 4)
    var cl = CodeLine(cursor.pos, raw.content_end, raw.end, cursor.virtual_spaces())
    var n = Node(NodeKind.CodeBlock, start, raw.end)
    n.fenced = False
    n.code_lines.append(cl)
    var id = bp.add_child(parent, n^)
    bp.open.append(id)
    bp.clear_open_blank()
    bp.extend_open_ends(raw.end)


def try_build_table(
    mut bp: BlockParser, hdr_line: SpanLine, var alignments: List[Alignment]
) -> Optional[TableNode]:
    var ncols = len(alignments)
    var t = TableNode()
    var header_cols = split_table_row_into(
        bp.bytes, hdr_line.start, hdr_line.end, ncols, t.cells, bp.collect_cells
    )
    if header_cols != ncols:
        return None
    t.alignments = alignments^
    t.header_start = hdr_line.start
    t.header_end_off = hdr_line.end
    t.header_end = len(t.cells)
    return t^


def try_upgrade_table(mut bp: BlockParser, tip: Int, var alignments: List[Alignment], raw_end: Int) -> Int:
    """Returns 0 (Upgraded), 1 (Cleared) or 2 (Unchanged)."""
    var lines = bp.arena[tip].lines.copy()
    bp.arena[tip].kind = NodeKind.Removed
    if len(lines) > 1 or bp.bytes[lines[0].start] == 91:
        var st = bp.arena[tip].refdef_state
        extract_refdefs(bp.bytes, lines, bp.refdefs, st, False)
        bp.arena[tip].refdef_state = st
    if bp.arena[tip].refdef_state.kind != RD_WAIT:
        if len(lines) == 1:
            var hdr_line = lines[0]
            var t = try_build_table(bp, hdr_line, alignments.copy())
            if t:
                bp.arena[tip].start = hdr_line.start
                bp.arena[tip].end = raw_end
                bp.arena[tip].kind = NodeKind.Table
                bp.arena[tip].lines = List[SpanLine]()
                bp.arena[tip].table = len(bp.tables)
                bp.tables.append(t.take())
                bp.clear_open_blank()
                bp.extend_open_ends(raw_end)
                return 0
        elif (
            len(lines) > 1
            and bp.arena[tip].last_line_table_header
            and bp.options.contains(TABLES_INTERRUPT_PARAGRAPH)
        ):
            var hdr_line = lines[len(lines) - 1]
            var has_pipe = False
            for k in range(hdr_line.start, hdr_line.end):
                if bp.bytes[k] == 124 and (k == hdr_line.start or bp.bytes[k - 1] != 92):
                    has_pipe = True
                    break
            if has_pipe:
                var t = try_build_table(bp, hdr_line, alignments.copy())
                if t:
                    _ = lines.pop()
                    bp.arena[tip].start = lines[0].start
                    bp.arena[tip].end = lines[len(lines) - 1].end
                    bp.arena[tip].kind = NodeKind.Paragraph
                    bp.arena[tip].lines = lines^
                    _ = bp.open.pop()
                    var parent = bp.open[len(bp.open) - 1]
                    var tn = Node(NodeKind.Table, hdr_line.start, raw_end)
                    tn.table = len(bp.tables)
                    bp.tables.append(t.take())
                    var table_id = bp.add_child(parent, tn^)
                    bp.open.append(table_id)
                    bp.clear_open_blank()
                    bp.extend_open_ends(raw_end)
                    return 0
    if len(lines) == 0:
        bp.arena[tip].lines = lines^
        return 1
    bp.arena[tip].start = lines[0].start
    bp.arena[tip].kind = NodeKind.Paragraph
    bp.arena[tip].lines = lines^
    return 2


def try_open_list_item(
    mut bp: BlockParser,
    raw_end: Int,
    cursor: Cursor,
    last_matched: Int,
    depth: Int,
    interrupts: Bool,
) -> Optional[Cursor]:
    var marker = match_list_marker(bp.bytes, cursor)
    if not marker.ok:
        return None
    var top_matched = bp.open[last_matched]
    var is_list = bp.arena[top_matched].kind == NodeKind.List
    var same_list = (
        is_list
        and bp.arena[top_matched].ordered == marker.ordered
        and bp.arena[top_matched].delimiter == marker.delimiter
    )
    if interrupts and not is_list and (marker.rest_blank or (marker.ordered and marker.start != 1)):
        return None
    var needed = 1 if is_list else 2
    if depth + needed > bp.max_block_depth:
        return None
    bp.close_unmatched(last_matched, same_list)
    if not same_list:
        var parent = bp.open[len(bp.open) - 1]
        var ln = Node(NodeKind.List, marker.marker_start, raw_end)
        ln.ordered = marker.ordered
        ln.list_start = marker.start
        ln.delimiter = marker.delimiter
        ln.tight = True
        var list_id = bp.add_child(parent, ln^)
        bp.open.append(list_id)
    var list_id2 = bp.open[len(bp.open) - 1]
    var item = Node(NodeKind.Item, marker.marker_start, raw_end)
    item.padding = marker.padding
    var item_id = bp.add_child(list_id2, item^)
    bp.open.append(item_id)
    return marker.next
