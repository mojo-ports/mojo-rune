# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/span.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Source-span index populated during parsing for surgical DocumentMut edits.

Option<usize> fields use -1 for None (section_idx, parent_inline_*); Option<Span> uses has_line_span."""

from rune_toml.toml_error import TSpan


@fieldwise_init
struct PathSpan(Copyable, Equatable, Defaultable):
    """Slice descriptor into SpanIndex.seg_off/seg_len."""

    var start: Int
    var len: Int

    def __init__(out self):
        self.start = 0
        self.len = 0

    def is_empty(self) -> Bool:
        return self.len == 0

    def __eq__(self, other: Self) -> Bool:
        return self.start == other.start and self.len == other.len


@fieldwise_init
struct EntrySpan(Copyable):
    var path: PathSpan
    var val_span: TSpan
    var has_line_span: Bool
    var line_span: TSpan
    var section_idx: Int
    var parent_inline_idx: Int
    var parent_inline_pos: Int


@fieldwise_init
struct InlineTableSpan(Copyable):
    var path: PathSpan
    var open_brace: Int
    var close_brace: Int
    var entries: List[TSpan]


@fieldwise_init
struct SectionSpan(Copyable):
    var path: PathSpan
    var has_header_line: Bool
    var header_line: TSpan
    var last_entry_end: Int
    var in_aot: Bool


struct SpanIndex(Copyable, Defaultable):
    var entries: List[EntrySpan]
    var inline_tables: List[InlineTableSpan]
    var sections: List[SectionSpan]
    var key_arena: List[UInt8]
    var seg_off: List[Int]
    var seg_len: List[Int]

    def __init__(out self):
        self.entries = List[EntrySpan]()
        self.inline_tables = List[InlineTableSpan]()
        self.sections = List[SectionSpan]()
        self.key_arena = List[UInt8]()
        self.seg_off = List[Int]()
        self.seg_len = List[Int]()

    def push_path(mut self, prefix: PathSpan, suffix: List[String]) -> Optional[PathSpan]:
        """Appends prefix followed by decoded suffix segments (ancestor descriptors are copied,
        ancestor key bytes are not duplicated). The u32 overflow checks of Rust are not ported."""
        if len(suffix) == 0:
            return prefix.copy()
        var start = len(self.seg_off)
        var total = prefix.len + len(suffix)
        for k in range(prefix.len):
            self.seg_off.append(self.seg_off[prefix.start + k])
            self.seg_len.append(self.seg_len[prefix.start + k])
        for seg in suffix:
            var cursor = len(self.key_arena)
            var sb = seg.as_bytes()
            for k in range(len(sb)):
                self.key_arena.append(sb[k])
            self.seg_off.append(cursor)
            self.seg_len.append(len(sb))
        return PathSpan(start, total)

    def path_len(self, span: PathSpan) -> Int:
        return span.len

    def path_seg(self, span: PathSpan, i: Int) -> String:
        var off = self.seg_off[span.start + i]
        var n = self.seg_len[span.start + i]
        return String(unsafe_from_utf8=Span(self.key_arena)[off : off + n])

    def path_segs(self, span: PathSpan) -> List[String]:
        var out = List[String]()
        for i in range(span.len):
            out.append(self.path_seg(span, i))
        return out^

    def path_eq(self, span: PathSpan, parts: List[String]) -> Bool:
        if span.len != len(parts):
            return False
        for i in range(span.len):
            if self.path_seg(span, i) != parts[i]:
                return False
        return True

    def path_starts_with(self, span: PathSpan, prefix: List[String]) -> Bool:
        if span.len < len(prefix):
            return False
        for i in range(len(prefix)):
            if self.path_seg(span, i) != prefix[i]:
                return False
        return True

    def path_is_prefix(self, prefix: PathSpan, full: List[String]) -> Bool:
        if prefix.len > len(full):
            return False
        for i in range(prefix.len):
            if self.path_seg(prefix, i) != full[i]:
                return False
        return True


def line_span_of(input: String, span: TSpan) -> TSpan:
    """Expands span to include leading spaces/tabs and everything through the terminating newline."""
    var bytes = input.as_bytes()
    var start = span.start
    while start > 0 and (bytes[start - 1] == 32 or bytes[start - 1] == 9):
        start -= 1
    var end = span.end
    while end < len(bytes) and bytes[end] != 10:
        end += 1
    if end < len(bytes) and bytes[end] == 10:
        end += 1
    return TSpan(start, end)
