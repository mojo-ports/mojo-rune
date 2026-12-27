# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/parser.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strict TOML v1.0.0 iterative parser."""

from rune_toml.toml_arena import Arena, TableKind
from rune_toml.toml_error import TSpan, TomlError, TomlErrorKind
from rune_toml.toml_lex import Lexer
from rune_toml.toml_span import EntrySpan, InlineTableSpan, PathSpan, SectionSpan, SpanIndex, line_span_of
from rune_toml.toml_value import Value

comptime DEFAULT_MAX_DEPTH = 128


@fieldwise_init
struct ParseOptions(Copyable, Equatable):
    var max_depth: Int

    @staticmethod
    def default() -> Self:
        return Self(DEFAULT_MAX_DEPTH)

    def __eq__(self, other: Self) -> Bool:
        return self.max_depth == other.max_depth


def parse(input: String) raises TomlError -> Value:
    """Parses a complete TOML v1.0 document using ParseOptions.default()."""
    return parse_with(input, ParseOptions.default())


def parse_with(input: String, options: ParseOptions) raises TomlError -> Value:
    var parser = Parser(input, options.max_depth, False)
    parser.parse_document()
    return parser.arena.into_value()


def parse_indexed(input: String, options: ParseOptions) raises TomlError -> Tuple[Value, SpanIndex]:
    """Parses a document and returns both the root Value and its SpanIndex."""
    var parser = Parser(input, options.max_depth, True)
    parser.parse_document()
    var root = parser.arena.into_value()
    return (root^, parser.spans.copy())


@fieldwise_init
struct PendingInlineEntry(Copyable):
    var target_table: Int
    var leaf_key: String
    var full_path: PathSpan
    var stmt_start: Int


struct ValFrame(Copyable):
    """is_array: Array {node_idx, depth, start}; else InlineTable {..., entry}."""

    var is_array: Bool
    var node_idx: Int
    var depth: Int
    var start: Int
    var pending_base: Int
    var span_idx: Int  # -1 = None
    var path: PathSpan
    var in_aot: Bool
    var entry: PendingInlineEntry

    def __init__(out self, is_array: Bool, node_idx: Int, depth: Int, start: Int):
        self.is_array = is_array
        self.node_idx = node_idx
        self.depth = depth
        self.start = start
        self.pending_base = 0
        self.span_idx = -1
        self.path = PathSpan()
        self.in_aot = False
        self.entry = PendingInlineEntry(0, String(), PathSpan(), 0)


struct Parser(Copyable):
    var lex: Lexer
    var arena: Arena
    var current_table: Int
    var track_spans: Bool
    var spans: SpanIndex
    var current_path: PathSpan
    var active_section: Int  # -1 = None
    var keys_scratch: List[String]

    def __init__(out self, input: String, max_depth: Int, track_spans: Bool):
        self.lex = Lexer(input)
        self.arena = Arena(max_depth)
        self.current_table = 0
        self.track_spans = track_spans
        self.spans = SpanIndex()
        self.current_path = PathSpan()
        self.active_section = -1
        self.keys_scratch = List[String]()
        if track_spans:
            self.spans.sections.append(SectionSpan(PathSpan(), False, TSpan(), 0, False))
            self.active_section = 0

    def parse_document(mut self) raises TomlError:
        while True:
            self.lex.skip_ws_comment_newlines()
            var b = self.lex.peek()
            if b < 0:
                break
            if b == 91:
                self.parse_header(self.lex.peek_at(1) == 91)
            else:
                self.parse_top_keyval()
        self.arena.seal_pending(0, TableKind.Explicit)

    def parse_header(mut self, is_aot: Bool) raises TomlError:
        self.arena.seal_pending(0, TableKind.Explicit)
        var open = self.lex.pos
        var brackets = 2 if is_aot else 1
        self.lex.advance(brackets)
        self.lex.skip_ws()
        self.lex.scan_key_into(self.keys_scratch)
        self.lex.skip_ws()
        var close_ok: Bool
        if is_aot:
            close_ok = self.lex.peek() == 93 and self.lex.peek_at(1) == 93
        else:
            close_ok = self.lex.peek() == 93
        if not close_ok:
            raise self.lex.err(TomlErrorKind.ExpectedTableClose, self.lex.pos)
        self.lex.advance(brackets)
        var close_end = self.lex.pos
        self.lex.expect_eol_or_eof()

        var table_idx: Int
        var in_aot: Bool
        try:
            var r = self.arena.open_header(self.keys_scratch, is_aot)
            table_idx = r[0]
            in_aot = r[1]
        except e:
            raise self.lex.err(e.kind, open)
        self.current_table = table_idx
        self.active_section = -1

        if self.track_spans:
            var p = self.spans.push_path(PathSpan(), self.keys_scratch)
            if not p:
                raise self.lex.err(TomlErrorKind.UnsupportedEdit, open)
            var path = p.value().copy()
            self.current_path = path.copy()
            var header_line = line_span_of(self.lex.input, TSpan(open, close_end))
            var idx = len(self.spans.sections)
            self.spans.sections.append(SectionSpan(path^, True, header_line.copy(), header_line.end, is_aot or in_aot))
            self.active_section = idx

    def parse_top_keyval(mut self) raises TomlError:
        var stmt_start = self.lex.pos
        self.lex.scan_key_into(self.keys_scratch)
        self.lex.skip_ws()
        if self.lex.peek() != 61:
            raise self.lex.err(TomlErrorKind.ExpectedEquals, self.lex.pos)
        self.lex.advance(1)
        self.lex.skip_ws()

        var target_table: Int
        var target_depth: Int
        try:
            var r = self.arena.resolve_dotted_target(self.current_table, self.keys_scratch)
            target_table = r[0]
            target_depth = r[1]
        except e:
            raise self.lex.err(e.kind, stmt_start)
        var in_aot = self.arena.table_in_aot(target_table)
        var full_path = Optional[PathSpan](None)
        if not in_aot and self.track_spans:
            var p = self.spans.push_path(self.current_path, self.keys_scratch)
            if not p:
                raise self.lex.err(TomlErrorKind.UnsupportedEdit, stmt_start)
            full_path = p.value().copy()
        var value_path = Optional[PathSpan](None)
        if self.lex.peek() == 123:
            value_path = full_path.copy()
        if len(self.keys_scratch) == 0:
            raise self.lex.err(TomlErrorKind.ExpectedKey, stmt_start)
        var leaf_key = self.keys_scratch.pop()

        var pv = self.parse_value(target_depth, value_path, in_aot)
        var val_node = pv[0]
        var val_span = pv[1].copy()
        self.lex.expect_eol_or_eof()

        self.arena.table_insert(target_table, leaf_key, val_node)

        if self.track_spans:
            var line_span = line_span_of(self.lex.input, TSpan(stmt_start, val_span.end))
            if self.active_section >= 0:
                self.spans.sections[self.active_section].last_entry_end = line_span.end
            if full_path:
                self.spans.entries.append(
                    EntrySpan(full_path.value().copy(), val_span^, True, line_span^, self.active_section, -1, -1)
                )

    def start_inline_entry(mut self, tbl_node: Int, span_idx: Int, table_path: PathSpan) raises TomlError -> PendingInlineEntry:
        var stmt_start = self.lex.pos
        self.lex.scan_key_into(self.keys_scratch)
        self.lex.skip_ws()
        if self.lex.peek() != 61:
            raise self.lex.err(TomlErrorKind.ExpectedEquals, self.lex.pos)
        self.lex.advance(1)
        self.lex.skip_ws()
        var nb = self.lex.peek()
        if nb == 10 or nb == 13 or nb == 35:
            raise self.lex.err(TomlErrorKind.NewlineInInlineTable, self.lex.pos)
        var target_table: Int
        try:
            var r = self.arena.resolve_dotted_target(tbl_node, self.keys_scratch)
            target_table = r[0]
        except e:
            raise self.lex.err(e.kind, stmt_start)
        var full_path = PathSpan()
        if span_idx >= 0 and self.track_spans:
            var p = self.spans.push_path(table_path, self.keys_scratch)
            if not p:
                raise self.lex.err(TomlErrorKind.UnsupportedEdit, stmt_start)
            full_path = p.value().copy()
        if len(self.keys_scratch) == 0:
            raise self.lex.err(TomlErrorKind.ExpectedKey, stmt_start)
        var leaf_key = self.keys_scratch.pop()
        return PendingInlineEntry(target_table, leaf_key^, full_path^, stmt_start)

    def check_depth(self, parent_depth: Int, offset: Int) raises TomlError -> Int:
        try:
            return self.arena.check_child_depth(parent_depth)
        except e:
            raise self.lex.err(e.kind, offset)

    def parse_value(
        mut self, base_depth: Int, record_path: Optional[PathSpan], in_aot: Bool
    ) raises TomlError -> Tuple[Int, TSpan]:
        var frames = List[ValFrame]()
        var next_path = record_path.copy()
        var next_depth = base_depth
        var next_in_aot = in_aot
        var array_depth = 0

        while True:
            var val_start = self.lex.pos
            var val_node: Int
            var val_span: TSpan
            var b = self.lex.peek()
            if b == 91:
                var depth = self.check_depth(next_depth, val_start)
                self.lex.advance(1)
                var node_idx = self.arena.push_static_array()
                self.lex.skip_ws_comment_newlines()
                if self.lex.peek() == 93:
                    self.lex.advance(1)
                    val_node = node_idx
                    val_span = TSpan(val_start, self.lex.pos)
                else:
                    next_path = None
                    next_depth = depth
                    array_depth += 1
                    next_in_aot = True
                    frames.append(ValFrame(True, node_idx, depth, val_start))
                    continue
            elif b == 123:
                var depth = self.check_depth(next_depth, val_start)
                self.lex.advance(1)
                var node_idx = self.arena.push_table(TableKind.Inline, depth, next_in_aot)
                var pending_base = self.arena.pending_mark()
                var table_path = PathSpan()
                if next_path:
                    table_path = next_path.value().copy()
                var span_idx = -1
                if self.track_spans and array_depth == 0 and not next_in_aot and not table_path.is_empty():
                    span_idx = len(self.spans.inline_tables)
                    self.spans.inline_tables.append(
                        InlineTableSpan(table_path.copy(), val_start, val_start, List[TSpan]())
                    )
                self.lex.skip_ws_comment_newlines()
                if self.lex.peek() == 125:
                    var close_pos = self.lex.pos
                    self.lex.advance(1)
                    if span_idx >= 0:
                        self.spans.inline_tables[span_idx].close_brace = close_pos
                    self.arena.seal_pending(pending_base, TableKind.Inline)
                    val_node = node_idx
                    val_span = TSpan(val_start, close_pos + 1)
                else:
                    var entry = self.start_inline_entry(node_idx, span_idx, table_path)
                    next_depth = self.arena.table_depth(entry.target_table)
                    if span_idx >= 0 and self.lex.peek() == 123:
                        next_path = entry.full_path.copy()
                    else:
                        next_path = None
                    var fr = ValFrame(False, node_idx, 0, val_start)
                    fr.pending_base = pending_base
                    fr.span_idx = span_idx
                    fr.path = table_path.copy()
                    fr.in_aot = next_in_aot
                    fr.entry = entry^
                    frames.append(fr^)
                    continue
            else:
                var sc = self.lex.scan_scalar_value()
                val_node = self.arena.push_scalar(sc[0].copy())
                val_span = sc[1].copy()

            while True:
                if len(frames) == 0:
                    return (val_node, val_span^)
                var top = len(frames) - 1
                if frames[top].is_array:
                    var arr_node = frames[top].node_idx
                    var arr_depth = frames[top].depth
                    var arr_start = frames[top].start
                    self.arena.array_push(arr_node, val_node)
                    self.lex.skip_ws_comment_newlines()
                    var c = self.lex.peek()
                    if c == 44:
                        self.lex.advance(1)
                        self.lex.skip_ws_comment_newlines()
                        if self.lex.peek() == 93:
                            self.lex.advance(1)
                            _ = frames.pop()
                            array_depth -= 1
                            val_node = arr_node
                            val_span = TSpan(arr_start, self.lex.pos)
                            continue
                        next_depth = arr_depth
                        next_path = None
                        next_in_aot = True
                        break
                    elif c == 93:
                        self.lex.advance(1)
                        _ = frames.pop()
                        array_depth -= 1
                        val_node = arr_node
                        val_span = TSpan(arr_start, self.lex.pos)
                        continue
                    elif c < 0:
                        raise self.lex.err(TomlErrorKind.UnexpectedEof, self.lex.pos)
                    else:
                        raise self.lex.err(TomlErrorKind.ExpectedCommaOrEnd, self.lex.pos)
                else:
                    var tbl_node = frames[top].node_idx
                    var tbl_start = frames[top].start
                    var p_base = frames[top].pending_base
                    var s_idx = frames[top].span_idx
                    var tbl_path = frames[top].path.copy()
                    var parent_in_aot = frames[top].in_aot
                    var stmt_span = TSpan(frames[top].entry.stmt_start, val_span.end)
                    var leaf_key = frames[top].entry.leaf_key
                    var full_path = frames[top].entry.full_path.copy()
                    var target_table = frames[top].entry.target_table

                    self.arena.table_insert(target_table, leaf_key, val_node)
                    if s_idx >= 0 and self.track_spans:
                        var entry_pos = len(self.spans.inline_tables[s_idx].entries)
                        self.spans.inline_tables[s_idx].entries.append(stmt_span.copy())
                        self.spans.entries.append(
                            EntrySpan(full_path^, val_span.copy(), False, TSpan(), -1, s_idx, entry_pos)
                        )

                    self.lex.skip_ws_comment_newlines()
                    var c = self.lex.peek()
                    if c == 44:
                        self.lex.advance(1)
                        self.lex.skip_ws_comment_newlines()
                        if self.lex.peek() == 125:
                            var close_pos = self.lex.pos
                            self.lex.advance(1)
                            if s_idx >= 0 and self.track_spans:
                                self.spans.inline_tables[s_idx].close_brace = close_pos
                            self.arena.seal_pending(p_base, TableKind.Inline)
                            _ = frames.pop()
                            val_node = tbl_node
                            val_span = TSpan(tbl_start, close_pos + 1)
                            continue
                        var new_entry = self.start_inline_entry(tbl_node, s_idx, tbl_path)
                        next_depth = self.arena.table_depth(new_entry.target_table)
                        next_in_aot = parent_in_aot
                        if s_idx >= 0 and self.lex.peek() == 123:
                            next_path = new_entry.full_path.copy()
                        else:
                            next_path = None
                        frames[top].entry = new_entry^
                        break
                    elif c == 125:
                        var close_pos = self.lex.pos
                        self.lex.advance(1)
                        if s_idx >= 0 and self.track_spans:
                            self.spans.inline_tables[s_idx].close_brace = close_pos
                        self.arena.seal_pending(p_base, TableKind.Inline)
                        _ = frames.pop()
                        val_node = tbl_node
                        val_span = TSpan(tbl_start, close_pos + 1)
                        continue
                    elif c < 0:
                        raise self.lex.err(TomlErrorKind.UnexpectedEof, self.lex.pos)
                    else:
                        raise self.lex.err(TomlErrorKind.ExpectedCommaOrEnd, self.lex.pos)
