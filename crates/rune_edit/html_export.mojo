# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html.rs,
# crates/rune-edit/src/html/serialize.rs and crates/rune-text-types/src/block.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HTML export of block-formatted text with no inline marks or images.

The block and soft-break indices refer to LF-delimited lines. Selection offsets
refer to UTF-8 bytes and are clamped down to the nearest scalar boundary.
"""

from rune_text_types.tt_direction import Direction, Flow
from rune_unicode.utf8 import floor_boundary


def _escape[attribute: Bool](text: String, start: Int, end: Int, mut out: String):
    var bytes = text.as_bytes()
    var last = start
    for i in range(start, end):
        var replacement: String
        match bytes[i]:
            case 38:
                replacement = "&amp;"
            case 60:
                replacement = "&lt;"
            case 62:
                replacement = "&gt;"
            case 34:
                replacement = "&quot;"
            case _:
                comptime if attribute:
                    match bytes[i]:
                        case 39:
                            replacement = "&#39;"
                        case 0:
                            replacement = ""
                        case 9:
                            replacement = "&#9;"
                        case 13:
                            replacement = "&#13;"
                        case 10:
                            replacement = "&#10;"
                        case _:
                            continue
                else:
                    continue
        out += text[byte=last:i]
        out += replacement
        last = i + 1
    out += text[byte=last:end]


def escape_html(text: String, mut out: String):
    """Append escaped HTML text."""
    _escape[False](text, 0, text.byte_length(), out)


def escape_html_attr(text: String, mut out: String):
    """Append an escaped double-quoted HTML attribute value."""
    _escape[True](text, 0, text.byte_length(), out)


enum BlockKind(Copyable, ImplicitlyCopyable, Equatable):
    case Paragraph
    case Bullet
    case Numbered
    case Quote
    case Code
    case Heading
    case Rule


struct Block(Copyable, ImplicitlyCopyable, Equatable):
    var kind: BlockKind
    var level: Int

    def __init__(out self, kind: BlockKind = BlockKind.Paragraph, level: Int = 0):
        self.kind = kind
        if kind == BlockKind.Bullet or kind == BlockKind.Numbered:
            self.level = min(max(level, 0), 3)
        elif kind == BlockKind.Heading:
            self.level = min(max(level, 1), 6)
        else:
            self.level = 0

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.level == other.level

    def is_list(self) -> Bool:
        return self.kind == BlockKind.Bullet or self.kind == BlockKind.Numbered


@fieldwise_init
struct _Paragraph(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var block: Block
    var soft: Bool
    var direction: Optional[Direction]

    def dir_attr(self, has_rtl: Bool) -> String:
        if not has_rtl:
            return ""
        if self.block.kind == BlockKind.Code:
            return ' dir="ltr"'
        if not self.direction:
            return ""
        return ' dir="rtl"' if self.direction.value().is_rtl() else ' dir="ltr"'


def _collect_paragraphs(
    text: String,
    start: Int,
    end: Int,
    blocks: Span[Block, _],
    soft_breaks: Span[Int, _],
    forced_dir: Optional[Flow],
) -> Tuple[List[_Paragraph], Bool]:
    var bytes = text.as_bytes()
    var soft = List[Int]()
    soft.extend(soft_breaks)
    sort(soft)
    var soft_index = 0
    var line = 0
    var line_start = 0
    var direction = Optional[Direction]()
    var previous = Block()
    var has_rtl = False
    var paragraphs = List[_Paragraph]()
    while line_start <= end:
        var line_end = line_start
        while line_end < len(bytes) and bytes[line_end] != 10:
            line_end += 1
        var block = blocks[line] if line < len(blocks) else Block()
        if block.kind == BlockKind.Rule and line_start != line_end:
            block = Block()
        if forced_dir:
            direction = Direction.Rtl if forced_dir.value() == Flow.Rtl else Direction.Ltr
        else:
            var own_direction = Direction.of(String(text[byte=line_start:line_end]))
            if own_direction:
                direction = own_direction
        var sub_start = max(line_start, start)
        var sub_end = min(line_end, end)
        if sub_start < sub_end or (
            sub_start == sub_end
            and (start == end or (line_start >= start and line_end <= end))
        ):
            while soft_index < len(soft) and soft[soft_index] < line:
                soft_index += 1
            var soft_break = (
                line_start > start
                and block.kind != BlockKind.Rule
                and previous.kind != BlockKind.Rule
                and soft_index < len(soft)
                and soft[soft_index] == line
            )
            if block.kind != BlockKind.Code and direction and direction.value().is_rtl():
                has_rtl = True
            paragraphs.append(_Paragraph(sub_start, sub_end, block, soft_break, direction))
        if line_end == len(bytes):
            break
        previous = block
        line_start = line_end + 1
        line += 1
    return (paragraphs^, has_rtl)


def _emit_block(
    text: String,
    paragraphs: Span[_Paragraph, _],
    has_rtl: Bool,
    start: Int,
    tag: String,
    mut out: String,
) -> Int:
    var first = paragraphs[start]
    out += "<" + tag + first.dir_attr(has_rtl) + ">"
    _escape[False](text, first.start, first.end, out)
    var i = start + 1
    while i < len(paragraphs) and paragraphs[i].soft and paragraphs[i].block == first.block:
        out += "<br>"
        _escape[False](text, paragraphs[i].start, paragraphs[i].end, out)
        i += 1
    out += "</" + tag + ">"
    return i


def _close_list(kind: BlockKind, mut out: String):
    out += "</ul>" if kind == BlockKind.Bullet else "</ol>"


def _serialize(
    text: String,
    start: Int,
    end: Int,
    blocks: Span[Block, _],
    soft_breaks: Span[Int, _],
    forced_dir: Optional[Flow],
) -> String:
    if start == end and (len(blocks) == 0 or blocks[0].kind == BlockKind.Paragraph):
        return ""
    var paragraphs, has_rtl = _collect_paragraphs(text, start, end, blocks, soft_breaks, forced_dir)
    var out = String()
    var open_lists = List[BlockKind]()
    var i = 0
    while i < len(paragraphs):
        var paragraph = paragraphs[i]
        var kind = paragraph.block.kind
        if kind == BlockKind.Code:
            out += "<pre" + paragraph.dir_attr(has_rtl) + "><code>"
            _escape[False](text, paragraph.start, paragraph.end, out)
            i += 1
            while i < len(paragraphs) and paragraphs[i].block.kind == BlockKind.Code:
                out += "\n"
                _escape[False](text, paragraphs[i].start, paragraphs[i].end, out)
                i += 1
            out += "</code></pre>"
        elif paragraph.block.is_list():
            while i < len(paragraphs) and paragraphs[i].block.is_list():
                var item = paragraphs[i]
                var target_depth = item.block.level + 1
                while len(open_lists) > target_depth:
                    _close_list(open_lists.pop(), out)
                if len(open_lists) == target_depth and open_lists[len(open_lists) - 1] != item.block.kind:
                    _close_list(open_lists.pop(), out)
                while len(open_lists) < target_depth:
                    var list_kind = item.block.kind
                    if len(open_lists) > 0 and len(open_lists) + 1 < target_depth:
                        list_kind = open_lists[len(open_lists) - 1]
                    out += "<ul" if list_kind == BlockKind.Bullet else "<ol"
                    out += item.dir_attr(has_rtl) + ">"
                    open_lists.append(list_kind)
                i = _emit_block(text, Span(paragraphs), has_rtl, i, "li", out)
            while len(open_lists) > 0:
                _close_list(open_lists.pop(), out)
        elif kind == BlockKind.Rule:
            out += "<hr>"
            i += 1
        else:
            var tag = "p"
            if kind == BlockKind.Quote:
                tag = "blockquote"
            elif kind == BlockKind.Heading:
                tag = "h" + String(paragraph.block.level)
            i = _emit_block(text, Span(paragraphs), has_rtl, i, tag, out)
    return out^


def to_html(
    text: String,
    blocks: List[Block] = [],
    soft_breaks: List[Int] = [],
    forced_dir: Optional[Flow] = None,
) -> String:
    """Export the whole document."""
    return _serialize(text, 0, text.byte_length(), Span(blocks), Span(soft_breaks), forced_dir)


def selected_html_range(
    text: String,
    start: Int,
    end: Int,
    blocks: List[Block] = [],
    soft_breaks: List[Int] = [],
    forced_dir: Optional[Flow] = None,
    secure: Bool = False,
) -> String:
    """Export the selected range, returning an empty string for secure or empty selections."""
    if secure:
        return ""
    var bytes = text.as_bytes()
    var a = floor_boundary(bytes, max(0, start))
    var b = floor_boundary(bytes, max(0, end))
    if a >= b:
        return ""
    return _serialize(text, a, b, Span(blocks), Span(soft_breaks), forced_dir)
