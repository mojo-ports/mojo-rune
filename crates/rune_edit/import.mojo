# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html.rs
# and crates/rune-edit/src/html/parse.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Import HTML fragments into plain text, block kinds, and soft-break indices."""

from rune_edit.html_export import Block, BlockKind
from rune_unicode.utf8 import cp_at, cp_len, prev_cp_start, push_cp


def _space(cp: UInt32) -> Bool:
    return (
        9 <= cp <= 13
        or cp == 32
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or 0x2000 <= cp <= 0x200A
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _ascii_space(byte: UInt8) -> Bool:
    return byte == 32 or (9 <= byte <= 13 and byte != 11)


def _control(cp: UInt32) -> Bool:
    return cp < 32 or 0x7F <= cp <= 0x9F


def _lower(byte: UInt8) -> UInt8:
    return byte + 32 if 65 <= byte <= 90 else byte


def _find(bytes: Span[UInt8, _], start: Int, end: Int, byte: UInt8) -> Int:
    var pos = start
    while pos < end and bytes[pos] != byte:
        pos += 1
    return pos


def _entity(name: String) -> Int:
    var bytes = name.as_bytes()
    if len(bytes) > 0 and bytes[0] == 35:
        var pos = 1
        var base = 10
        if pos < len(bytes) and _lower(bytes[pos]) == 120:
            base = 16
            pos += 1
        if pos < len(bytes) and bytes[pos] == 43:
            pos += 1
        if pos == len(bytes):
            return -1
        var value = 0
        while pos < len(bytes):
            var byte = _lower(bytes[pos])
            var digit = -1
            if 48 <= byte <= 57:
                digit = Int(byte) - 48
            elif 97 <= byte <= 102:
                digit = Int(byte) - 87
            if digit < 0 or digit >= base:
                return -1
            value = value * base + digit
            if value > 0x10FFFF:
                return -1
            pos += 1
        return -1 if 0xD800 <= value <= 0xDFFF else value

    match name:
        case "amp" | "AMP":
            return 38
        case "lt" | "LT":
            return 60
        case "gt" | "GT":
            return 62
        case "quot" | "QUOT":
            return 34
        case "apos":
            return 39
        case "nbsp" | "NBSP":
            return 0xA0
        case "copy":
            return 0xA9
        case "mdash":
            return 0x2014
        case "ndash":
            return 0x2013
        case "hellip":
            return 0x2026
        case "lsquo":
            return 0x2018
        case "rsquo":
            return 0x2019
        case "ldquo":
            return 0x201C
        case "rdquo":
            return 0x201D
        case "bull":
            return 0x2022
        case "colon":
            return 58
        case "Tab":
            return 9
        case "NewLine":
            return 10
        case _:
            return -1


def _decode(html: String, start: Int, end: Int) -> String:
    var bytes = html.as_bytes()
    var pos = _find(bytes, start, end, 38)
    if pos == end:
        return String(html[byte=start:end])
    var out = String(html[byte=start:pos])
    while pos < end:
        var window_end = min(end, pos + 34)
        var semi = _find(bytes, pos + 1, window_end, 59)
        var cp = (
            _entity(String(html[byte = pos + 1 : semi])) if semi
            < window_end else -1
        )
        if cp < 0:
            out += "&"
            pos += 1
        else:
            push_cp(out, UInt32(cp))
            pos = semi + 1
        var next = _find(bytes, pos, end, 38)
        out += html[byte=pos:next]
        pos = next
    return out^


def _tag_end(bytes: Span[UInt8, _], start: Int) -> Int:
    var quote: UInt8 = 0
    var expect_value = False
    var fallback = len(bytes)
    for pos in range(start, len(bytes)):
        var byte = bytes[pos]
        if quote:
            if byte == quote:
                quote = 0
                fallback = len(bytes)
            elif byte == 62 and fallback == len(bytes):
                fallback = pos
        elif byte == 62:
            return pos
        elif byte == 61:
            expect_value = True
        elif expect_value and (byte == 34 or byte == 39):
            quote = byte
            expect_value = False
        elif not _ascii_space(byte):
            expect_value = False
    return fallback


def _self_closing(bytes: Span[UInt8, _], start: Int, end: Int) -> Bool:
    if bytes[end - 1] != 47:
        return False
    var pos = start
    while pos < end:
        while pos < end and _ascii_space(bytes[pos]):
            pos += 1
        if pos == end:
            break
        if bytes[pos] == 47:
            while pos < end and bytes[pos] == 47:
                pos += 1
            if pos == end:
                return True
            continue
        while (
            pos < end
            and not _ascii_space(bytes[pos])
            and bytes[pos] != 61
            and bytes[pos] != 47
        ):
            pos += 1
        while pos < end and _ascii_space(bytes[pos]):
            pos += 1
        if pos == end or bytes[pos] != 61:
            continue
        pos += 1
        while pos < end and _ascii_space(bytes[pos]):
            pos += 1
        if pos == end:
            break
        var byte = bytes[pos]
        if byte == 34 or byte == 39:
            pos = min(end, _find(bytes, pos + 1, end, byte) + 1)
        else:
            while pos < end and not _ascii_space(bytes[pos]):
                pos += 1
    return False


def _skip_space(bytes: Span[UInt8, _], start: Int, end: Int) -> Int:
    var pos = start
    while pos < end:
        var cp = cp_at(bytes, pos)
        if not _space(cp):
            break
        pos += cp_len(cp)
    return pos


def _name_end[
    stop_at_angle: Bool = False
](bytes: Span[UInt8, _], start: Int, end: Int) -> Int:
    var pos = start
    while pos < end:
        var cp = cp_at(bytes, pos)
        if cp == 47 or (stop_at_angle and cp == 62) or _space(cp):
            break
        pos += cp_len(cp)
    return pos


def _name(html: String, start: Int, end: Int) -> String:
    var bytes = html.as_bytes()
    var name = String()
    var chunk = start
    for pos in range(start, end):
        if 65 <= bytes[pos] <= 90:
            name += html[byte=chunk:pos]
            push_cp(name, UInt32(_lower(bytes[pos])))
            chunk = pos + 1
    name += html[byte=chunk:end]
    return name^


def _heading(tag: String) -> Int:
    var bytes = tag.as_bytes()
    if len(bytes) == 2 and bytes[0] == 104 and 49 <= bytes[1] <= 54:
        return Int(bytes[1]) - 48
    return 0


def _is_block_child(tag: String) -> Bool:
    match tag:
        case "p" | "div" | "ul" | "ol" | "li" | "blockquote" | "pre" | "hr":
            return True
        case _:
            return _heading(tag) != 0


def _skip_raw(bytes: Span[UInt8, _], start: Int, tag: String) -> Int:
    var name = tag.as_bytes()
    var limit = len(bytes) - len(name) - 2
    var pos = start
    while pos < limit:
        pos = _find(bytes, pos, limit, 60)
        if pos == limit:
            break
        var after = pos + 2 + len(name)
        if bytes[pos + 1] == 47 and (
            bytes[after] == 62
            or bytes[after] == 47
            or _ascii_space(bytes[after])
        ):
            var matches = True
            for index in range(len(name)):
                if _lower(bytes[pos + 2 + index]) != name[index]:
                    matches = False
                    break
            if matches:
                return min(len(bytes), _find(bytes, after, len(bytes), 62) + 1)
        pos += 1
    return len(bytes)


@fieldwise_init
struct HtmlImport(Movable):
    """Block metadata describes LF-delimited lines, with zero-based soft-break indices.
    """

    var text: String
    var blocks: List[Block]
    var soft_breaks: List[Int]


struct _Parser(Movable):
    var result: HtmlImport
    var tags: List[String]
    var lists: List[BlockKind]
    var in_pre: Int
    var in_quote: Int
    var in_li: Int
    var line_has_block: Bool
    var line_open: Bool
    var line_has_content: Bool
    var deferred_br: Int

    def __init__(out self):
        self.result = HtmlImport(String(), [Block()], List[Int]())
        self.tags = []
        self.lists = []
        self.in_pre = 0
        self.in_quote = 0
        self.in_li = 0
        self.line_has_block = False
        self.line_open = False
        self.line_has_content = False
        self.deferred_br = -1

    def default_block(self) -> Block:
        if self.in_pre:
            return Block(BlockKind.Code)
        if self.in_li and len(self.lists) > 0:
            return Block(self.lists[len(self.lists) - 1], len(self.lists) - 1)
        if self.in_quote:
            return Block(BlockKind.Quote)
        return Block()

    def start_block(mut self, block: Block):
        if (
            not self.line_has_block or self.line_open
        ) and not self.line_has_content:
            self.result.blocks[len(self.result.blocks) - 1] = block
        else:
            self.result.text += "\n"
            self.result.blocks.append(block)
        self.line_has_block = True
        self.line_open = True
        self.line_has_content = False

    def push_br(mut self):
        var block = self.result.blocks[len(self.result.blocks) - 1]
        self.result.text += "\n"
        self.result.blocks.append(block)
        if not self.in_pre:
            self.result.soft_breaks.append(len(self.result.blocks) - 1)

    def br(mut self):
        if self.deferred_br == self.result.text.byte_length():
            self.push_br()
            self.line_has_block = True
            self.line_open = True
        self.deferred_br = -1
        if self.in_pre:
            self.push_br()
            self.line_has_content = False
        else:
            self.deferred_br = self.result.text.byte_length()
            self.line_has_block = True
            self.line_open = True
            self.line_has_content = True

    def open_tag(mut self, tag: String, self_closing: Bool):
        match tag:
            case "br":
                self.br()
                return
            case "hr":
                if not self.in_pre:
                    self.deferred_br = -1
                    self.start_block(Block(BlockKind.Rule))
                    self.line_open = False
                    self.line_has_content = True
                return
            case "img" | "area" | "base" | "col" | "embed" | "input" | "link" | "meta" | "source" | "track" | "wbr":
                return
            case _:
                pass
        if self_closing or len(self.tags) >= 512:
            return
        match tag:
            case "ul" | "ol":
                self.lists.append(
                    BlockKind.Bullet if tag == "ul" else BlockKind.Numbered
                )
                if self.line_has_content:
                    self.line_open = False
            case "li":
                self.in_li += 1
                self.start_block(self.default_block())
            case "blockquote":
                self.in_quote += 1
                self.start_block(self.default_block())
            case "pre":
                self.in_pre += 1
                self.start_block(Block(BlockKind.Code))
            case "p" | "div":
                self.start_block(self.default_block())
            case _:
                var heading = _heading(tag)
                if heading:
                    self.start_block(
                        Block(BlockKind.Code) if self.in_pre else Block(
                            BlockKind.Heading, heading
                        )
                    )
        self.tags.append(tag.copy())

    def close_tag(mut self, tag: String):
        var index = len(self.tags) - 1
        while index >= 0 and self.tags[index] != tag:
            index -= 1
        if index < 0:
            return
        while len(self.tags) > index:
            var popped = self.tags.pop()
            match popped:
                case "ul" | "ol":
                    _ = self.lists.pop()
                case "li":
                    self.in_li -= 1
                case "blockquote":
                    self.in_quote -= 1
                case "pre":
                    self.in_pre -= 1
                case _:
                    pass
            if _is_block_child(popped):
                self.line_open = False

    def append_pre(mut self, decoded: String):
        var bytes = decoded.as_bytes()
        var pos = 0
        while pos < len(bytes):
            var cp = cp_at(bytes, pos)
            pos += cp_len(cp)
            if cp == 13 and pos < len(bytes) and bytes[pos] == 10:
                continue
            if cp == 10 and self.line_open and not self.line_has_content:
                self.line_open = False
            elif cp == 10 or cp == 13:
                self.result.text += "\n"
                self.result.blocks.append(Block(BlockKind.Code))
                self.line_has_block = True
                self.line_open = False
                self.line_has_content = False
            elif cp == 9 or not _control(cp):
                push_cp(self.result.text, cp)
                self.line_has_block = True
                self.line_open = False
                self.line_has_content = True

    def append_text(mut self, decoded: String, html: String, next_tag: Int):
        if self.in_pre:
            self.append_pre(decoded)
            return
        var bytes = decoded.as_bytes()
        var all_space = _skip_space(bytes, 0, len(bytes)) == len(bytes)
        if (
            not self.line_open
            and all_space
            and (not self.line_has_block or self.line_has_content)
        ):
            return
        var html_bytes = html.as_bytes()
        if (
            self.line_open
            and not self.line_has_content
            and all_space
            and next_tag < len(html_bytes)
        ):
            var start = _skip_space(html_bytes, next_tag + 1, len(html_bytes))
            var end = _name_end[True](html_bytes, start, len(html_bytes))
            if (
                end < len(html_bytes)
                and end - start <= 10
                and _is_block_child(_name(html, start, end))
            ):
                return
        if (
            not self.line_open
            and len(bytes)
            and (not self.line_has_block or self.line_has_content)
        ):
            if not self.line_has_block or not all_space:
                self.start_block(self.default_block())
        if self.deferred_br == self.result.text.byte_length():
            if all_space:
                return
            self.push_br()
        if not all_space:
            self.deferred_br = -1

        var prev_space = (
            self.result.text.byte_length() == 0
            or self.result.text.endswith(" ")
            or self.result.text.endswith("\n")
        )
        var pos = 0
        var wrote = False
        while pos < len(bytes):
            var cp = cp_at(bytes, pos)
            pos += cp_len(cp)
            if cp == 0xA0 or (not _space(cp) and not _control(cp)):
                push_cp(self.result.text, cp)
                prev_space = False
                wrote = True
            elif _space(cp) and not prev_space:
                self.result.text += " "
                prev_space = True
                wrote = True
        if wrote:
            self.line_has_block = True
            self.line_open = True
            self.line_has_content = True


def parse_html(html: String) -> HtmlImport:
    """Read a fragment using Rune's block and whitespace rules.

    Inline styling, link targets, and image callbacks are outside this text-and-block API.
    """
    var parser = _Parser()
    var bytes = html.as_bytes()
    var pos = 0
    while pos < len(bytes):
        if bytes[pos] != 60:
            var next = _find(bytes, pos, len(bytes), 60)
            parser.append_text(_decode(html, pos, next), html, next)
            pos = next
            continue
        if (
            pos + 4 <= len(bytes)
            and bytes[pos + 1] == 33
            and bytes[pos + 2] == 45
            and bytes[pos + 3] == 45
        ):
            pos += 4
            while pos + 3 <= len(bytes):
                if (
                    bytes[pos] == 45
                    and bytes[pos + 1] == 45
                    and bytes[pos + 2] == 62
                ):
                    break
                pos += 1
            pos += 3
            continue
        if pos + 1 < len(bytes) and (
            bytes[pos + 1] == 33 or bytes[pos + 1] == 63
        ):
            pos = _find(bytes, pos + 2, len(bytes), 62) + 1
            continue
        var end = _tag_end(bytes, pos + 1)
        if end == len(bytes):
            parser.result.text += _decode(html, pos, end)
            break
        var start = _skip_space(bytes, pos + 1, end)
        pos = end + 1
        while end > start:
            var last = prev_cp_start(bytes, end)
            if not _space(cp_at(bytes, last)):
                break
            end = last
        if start == end:
            continue
        var closing = bytes[start] == 47
        if closing:
            while start < end and bytes[start] == 47:
                start += 1
            start = _skip_space(bytes, start, end)
        var name_end = _name_end(bytes, start, end)
        var tag = _name(html, start, name_end)
        if closing:
            parser.close_tag(tag)
            continue
        var self_closing = _self_closing(bytes, name_end, end)
        if tag == "script" or tag == "style" or tag == "head":
            if not self_closing:
                pos = _skip_raw(bytes, pos, tag)
        else:
            parser.open_tag(tag, self_closing)

    var result = HtmlImport(String(), List[Block](), List[Int]())
    swap(result, parser.result)
    var last = len(result.blocks) - 1
    if (
        last > 0
        and result.blocks[last].kind == BlockKind.Code
        and result.text.endswith("\n")
    ):
        if (
            not len(result.soft_breaks)
            or result.soft_breaks[len(result.soft_breaks) - 1] != last
        ):
            var trimmed = String(
                result.text[byte = 0 : result.text.byte_length() - 1]
            )
            result.text = trimmed^
            _ = result.blocks.pop()
    var line = 0
    var line_start = 0
    var output_bytes = result.text.as_bytes()
    for index in range(len(output_bytes) + 1):
        if index < len(output_bytes) and output_bytes[index] != 10:
            continue
        if line >= len(result.blocks):
            result.blocks.append(Block())
        elif index > line_start and result.blocks[line].kind == BlockKind.Rule:
            result.blocks[line] = Block()
        line += 1
        line_start = index + 1
    var keep = 0
    for index in range(len(result.soft_breaks)):
        var soft = result.soft_breaks[index]
        if (
            result.blocks[soft].kind != BlockKind.Rule
            and result.blocks[soft - 1].kind != BlockKind.Rule
        ):
            result.soft_breaks[keep] = soft
            keep += 1
    while len(result.soft_breaks) > keep:
        _ = result.soft_breaks.pop()
    return result^
