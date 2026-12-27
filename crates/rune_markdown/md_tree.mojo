# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown/src/blocks/tree.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Arena-backed block AST, open-block stack helpers, and CommonMark section 5.3 tightness checks.

Rust's `NodeKind` enum with payloads becomes a payload-free enum plus flat per-kind fields on
`Node`. Node ids are `Int` indices into `BlockParser.arena` (`-1` is `None`).
"""

from rune_markdown.md_refdef import RefDefState, extract_refdefs
from rune_markdown.md_types import Alignment, Options, ReferenceDefinitions, SpanLine, TableCellSlice
from rune_markdown.md_util import is_blank_slice, normalize_label, sub

comptime NONE = -1


enum NodeKind(Copyable, ImplicitlyCopyable, Equatable):
    case Document
    case BlockQuote
    case List
    case Item
    case FootnoteDef
    case Heading
    case Paragraph
    case CodeBlock
    case HtmlBlock
    case ThematicBreak
    case Table
    case Removed


enum OpenKind(Copyable, ImplicitlyCopyable, Equatable):
    case BlockQuote
    case List
    case Item
    case FootnoteDef
    case FencedCode
    case IndentedCode
    case Html
    case ParaOrTable
    case Other


@fieldwise_init
struct CodeLine(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var nl_end: Int
    var virtual_spaces: Int


@fieldwise_init
struct TableRow(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    # Exclusive end index into the table's flattened `cells`; 0 when cells are not collected.
    var cell_end: Int


struct TableNode(Copyable, Movable):
    var alignments: List[Alignment]
    var header_start: Int
    var header_end_off: Int
    # Exclusive end index of header cells in `cells`.
    var header_end: Int
    var cells: List[TableCellSlice]
    var rows: List[TableRow]

    def __init__(out self):
        self.alignments = List[Alignment]()
        self.header_start = 0
        self.header_end_off = 0
        self.header_end = 0
        self.cells = List[TableCellSlice]()
        self.rows = List[TableRow]()


struct Node(Copyable, Movable):
    var kind: NodeKind
    var start: Int
    var end: Int
    var first_child: Int
    var last_child: Int
    var next_sibling: Int
    var last_line_blank: Bool
    var last_line_table_header: Bool
    var refdef_state: RefDefState
    # List
    var ordered: Bool
    var list_start: Int
    var delimiter: UInt8
    var tight: Bool
    # Item
    var padding: Int
    # FootnoteDef label (source offsets)
    var label_start: Int
    var label_end: Int
    # Heading
    var level: Int
    # Heading / Paragraph / HtmlBlock lines
    var lines: List[SpanLine]
    # CodeBlock
    var fenced: Bool
    var fence_char: UInt8
    var fence_len: Int
    var fence_indent: Int
    var info_start: Int
    var info_end: Int
    var code_lines: List[CodeLine]
    # HtmlBlock
    var html_kind: Int
    # Table (index into BlockParser.tables)
    var table: Int

    def __init__(out self, kind: NodeKind, start: Int, end: Int):
        self.kind = kind
        self.start = start
        self.end = end
        self.first_child = NONE
        self.last_child = NONE
        self.next_sibling = NONE
        self.last_line_blank = False
        self.last_line_table_header = False
        self.refdef_state = RefDefState.pending()
        self.ordered = False
        self.list_start = 0
        self.delimiter = 0
        self.tight = True
        self.padding = 0
        self.label_start = 0
        self.label_end = 0
        self.level = 0
        self.lines = List[SpanLine]()
        self.fenced = False
        self.fence_char = 0
        self.fence_len = 0
        self.fence_indent = 0
        self.info_start = 0
        self.info_end = 0
        self.code_lines = List[CodeLine]()
        self.html_kind = 0
        self.table = NONE


struct BlockParser(Movable):
    var bytes: List[UInt8]
    var options: Options
    var max_block_depth: Int
    var collect_cells: Bool
    var arena: List[Node]
    var open: List[Int]
    var refdefs: ReferenceDefinitions
    var footnotes: Dict[String, Int]
    var tables: List[TableNode]

    def __init__(out self, var bytes: List[UInt8], options: Options, max_block_depth: Int, collect_cells: Bool):
        var n = len(bytes)
        self.bytes = bytes^
        self.options = options
        self.max_block_depth = max_block_depth
        self.collect_cells = collect_cells
        self.arena = List[Node]()
        self.arena.append(Node(NodeKind.Document, 0, n))
        self.open = List[Int]()
        self.open.append(0)
        self.refdefs = ReferenceDefinitions()
        self.footnotes = Dict[String, Int]()
        self.tables = List[TableNode]()

    def open_kind(self, id: Int) -> OpenKind:
        var k = self.arena[id].kind
        if k == NodeKind.BlockQuote:
            return OpenKind.BlockQuote
        if k == NodeKind.List:
            return OpenKind.List
        if k == NodeKind.Item:
            return OpenKind.Item
        if k == NodeKind.FootnoteDef:
            return OpenKind.FootnoteDef
        if k == NodeKind.CodeBlock:
            if self.arena[id].fenced:
                return OpenKind.FencedCode
            return OpenKind.IndentedCode
        if k == NodeKind.HtmlBlock:
            return OpenKind.Html
        if k == NodeKind.Paragraph or k == NodeKind.Table:
            return OpenKind.ParaOrTable
        return OpenKind.Other

    def container_depth(self, upto: Int) -> Int:
        var depth = 0
        for k in range(1, upto + 1):
            var kind = self.arena[self.open[k]].kind
            if (
                kind == NodeKind.BlockQuote
                or kind == NodeKind.List
                or kind == NodeKind.Item
                or kind == NodeKind.FootnoteDef
            ):
                depth += 1
        return depth

    def add_child(mut self, parent: Int, var node: Node) -> Int:
        var id = len(self.arena)
        self.arena.append(node^)
        var prev = self.arena[parent].last_child
        if prev != NONE:
            self.arena[prev].next_sibling = id
        else:
            self.arena[parent].first_child = id
        self.arena[parent].last_child = id
        return id

    def extend_open_ends(mut self, end: Int):
        for k in range(len(self.open)):
            var id = self.open[k]
            if end > self.arena[id].end:
                self.arena[id].end = end

    def clear_open_blank(mut self):
        for k in range(len(self.open)):
            self.arena[self.open[k]].last_line_blank = False

    def mark_ancestors_blank(mut self, upto_exclusive: Int):
        for k in range(1, upto_exclusive):
            var anc = self.open[k]
            if self.arena[anc].kind != NodeKind.BlockQuote:
                self.arena[anc].last_line_blank = True

    def close_node(mut self, id: Int):
        var kind = self.arena[id].kind
        if kind == NodeKind.Paragraph:
            var lines = self.arena[id].lines.copy()
            var st = self.arena[id].refdef_state
            extract_refdefs(self.bytes, lines, self.refdefs, st, True)
            self.arena[id].refdef_state = st
            if len(lines) == 0:
                self.arena[id].kind = NodeKind.Removed
                self.arena[id].lines = lines^
            else:
                self.arena[id].start = lines[0].start
                self.arena[id].end = lines[len(lines) - 1].end
                self.arena[id].lines = lines^
        elif kind == NodeKind.CodeBlock and not self.arena[id].fenced:
            while len(self.arena[id].code_lines) > 0:
                var l = self.arena[id].code_lines[len(self.arena[id].code_lines) - 1]
                if is_blank_slice(self.bytes, l.start, l.end):
                    _ = self.arena[id].code_lines.pop()
                else:
                    break
            var n = len(self.arena[id].code_lines)
            if n > 0:
                self.arena[id].end = self.arena[id].code_lines[n - 1].nl_end
        elif kind == NodeKind.List:
            self.arena[id].tight = compute_list_tight(self.arena, id)
        var child_end = self.arena[id].end
        if len(self.open) > 0:
            var parent = self.open[len(self.open) - 1]
            if child_end > self.arena[parent].end:
                self.arena[parent].end = child_end

    def close_unmatched(mut self, last_matched: Int, keep_list: Bool):
        while len(self.open) > last_matched + 1:
            var id = self.open.pop()
            self.close_node(id)
        if not keep_list and len(self.open) > 1:
            var top = self.open[len(self.open) - 1]
            if self.arena[top].kind == NodeKind.List:
                _ = self.open.pop()
                self.close_node(top)

    def finish_all(mut self):
        while len(self.open) > 1:
            var id = self.open.pop()
            self.close_node(id)


def compute_list_tight(arena: List[Node], list_id: Int) -> Bool:
    """CommonMark section 5.3: loose if two items or two direct children of an item are
    separated by a blank line."""
    var item_opt = arena[list_id].first_child
    while item_opt != NONE:
        var item_id = item_opt
        if arena[item_id].next_sibling != NONE and ends_with_blank_line(arena, item_id):
            return False
        var sub_opt = arena[item_id].first_child
        var seen_live = False
        var blank_after_live = False
        while sub_opt != NONE:
            var sub_id = sub_opt
            if arena[sub_id].kind == NodeKind.Removed:
                if seen_live and arena[sub_id].last_line_blank:
                    blank_after_live = True
            else:
                if seen_live and blank_after_live:
                    return False
                seen_live = True
                blank_after_live = ends_with_blank_line(arena, sub_id)
            sub_opt = arena[sub_id].next_sibling
        item_opt = arena[item_id].next_sibling
    return True


def last_live_child(arena: List[Node], parent: Int) -> Tuple[Int, Bool]:
    var last = arena[parent].last_child
    if last == NONE:
        return (NONE, False)
    if arena[last].kind != NodeKind.Removed:
        return (last, False)
    var live = NONE
    var blank_after = False
    var child = arena[parent].first_child
    while child != NONE:
        var id = child
        if arena[id].kind == NodeKind.Removed:
            if live != NONE and arena[id].last_line_blank:
                blank_after = True
        else:
            live = id
            blank_after = False
        child = arena[id].next_sibling
    return (live, blank_after)


def ends_with_blank_line(arena: List[Node], start: Int) -> Bool:
    var cur = start
    while True:
        if arena[cur].last_line_blank:
            return True
        var k = arena[cur].kind
        if k == NodeKind.List or k == NodeKind.Item:
            var r = last_live_child(arena, cur)
            if r[1]:
                return True
            if r[0] != NONE:
                cur = r[0]
            else:
                return False
        else:
            return False
