# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/marks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print marks, has_mark bits and blocks after selection mark operations, matching golden_rich_mark_ops."""

from rune_edit.html_export import Block, BlockKind
from rune_edit.mark_ops import has_mark, remove_mark, set_color, set_link, set_mark, toggle_mark
from rune_edit.marks import MARK_COLOR, MARK_LINK, Mark, MarkRange
from rune_edit.rich_document import RichEdit


def tok(b: Block) -> String:
    if b.kind == BlockKind.Paragraph:
        return "P"
    if b.kind == BlockKind.Bullet:
        return "B" + String(b.level)
    if b.kind == BlockKind.Numbered:
        return "N" + String(b.level)
    if b.kind == BlockKind.Quote:
        return "Q"
    if b.kind == BlockKind.Code:
        return "C"
    if b.kind == BlockKind.Heading:
        return "H" + String(b.level)
    return "R"


def mark_tok(m: Mark) -> String:
    if m.kind == 5:
        return "5:" + m.value
    if m.kind == 7:
        return "7:" + m.value
    return String(m.kind)


def next_state(state: Int) -> Int:
    return (state * 1664525 + 1013904223) & 0xFFFFFFFF


def make_mark(mut state: Int) -> Mark:
    var link_urls = List[String]()
    link_urls.append(String("https://a.test"))
    link_urls.append(String(" https://b.test "))
    var colors = List[String]()
    colors.append(String("#00ff00"))
    colors.append(String(" #F0A "))
    colors.append(String("not-hex"))
    colors.append(String("#abc"))
    colors.append(String("#ABCDEF"))
    colors.append(String("#12345"))
    colors.append(String("#gg0000"))
    colors.append(String("#Ab1"))
    state = next_state(state)
    var kind = (state >> 16) % 7
    state = next_state(state)
    var pick = (state >> 16) % 8
    if kind == 5:
        return Mark(kind, link_urls[pick % 2].copy())
    if kind == 6:
        return Mark(MARK_COLOR, colors[pick].copy())
    return Mark(kind)


def gen_marks(mut state: Int, text_len: Int) -> List[MarkRange]:
    var out = List[MarkRange]()
    state = next_state(state)
    var n = (state >> 16) % 6
    for _ in range(n):
        state = next_state(state)
        var start = (state >> 16) % (text_len + 3)
        state = next_state(state)
        var end = start + (state >> 16) % 5
        var mark = make_mark(state)
        out.append(MarkRange(start, end, mark^))
    return out^


def emit(case_id: Int, step: Int, edit: RichEdit):
    var line = String(case_id) + " " + String(step) + " " + String(len(edit.marks))
    for i in range(len(edit.marks)):
        line += " " + String(edit.marks[i].start) + "-" + String(edit.marks[i].end) + "-" + mark_tok(edit.marks[i].mark)
    var rng = edit.range()
    if rng[0] == rng[1]:
        line += " | ----"
    else:
        var bold = has_mark(edit, Mark(0))
        var italic = has_mark(edit, Mark(1))
        var link = has_mark(edit, Mark(MARK_LINK, String("")))
        var color = has_mark(edit, Mark(MARK_COLOR, String("")))
        line += " | " + String(Int(bold)) + String(Int(italic)) + String(Int(link)) + String(Int(color))
    line += " |"
    for b in edit.blocks_dense():
        line += " " + tok(b)
    print(line)


def main():
    var line_text = List[String]()
    line_text.append(String(""))
    line_text.append(String("a"))
    line_text.append(String("bc"))
    line_text.append(String("x y"))
    line_text.append(String("\u00e9"))
    line_text.append(String("\u6a19x"))
    var state = 2468
    for case_id in range(1500):
        state = next_state(state)
        var nlines = 1 + ((state >> 16) % 4)
        var text = String("")
        for i in range(nlines):
            state = next_state(state)
            if i > 0:
                text += "\n"
            text += line_text[(state >> 16) % 6]
        state = next_state(state)
        var nblocks = (state >> 16) % 8
        var blocks = List[Block]()
        for _ in range(nblocks):
            state = next_state(state)
            var k = (state >> 16) % 7
            state = next_state(state)
            var l = (state >> 16) % 8
            if k == 0:
                blocks.append(Block(BlockKind.Paragraph, 0))
            elif k == 1:
                blocks.append(Block(BlockKind.Bullet, l))
            elif k == 2:
                blocks.append(Block(BlockKind.Numbered, l))
            elif k == 3:
                blocks.append(Block(BlockKind.Quote, 0))
            elif k == 4:
                blocks.append(Block(BlockKind.Code, 0))
            elif k == 5:
                blocks.append(Block(BlockKind.Heading, l))
            else:
                blocks.append(Block(BlockKind.Rule, 0))
        var marks = gen_marks(state, text.byte_length())
        var edit = RichEdit.from_parts(text.copy(), marks^, blocks.copy())
        emit(case_id, 0, edit)
        var bounds = List[Int]()
        var tb = text.as_bytes()
        for i in range(len(tb) + 1):
            if i == len(tb) or (tb[i] & 0xC0) != 0x80:
                bounds.append(i)
        var nb = len(bounds)
        for step in range(1, 13):
            state = next_state(state)
            var op = (state >> 16) % 6
            state = next_state(state)
            var ia = (state >> 16) % nb
            state = next_state(state)
            var ib0 = (state >> 16) % nb
            var ib = ib0
            if ia == ib0:
                ib = (ia + 1) % nb
            edit.set_selection(bounds[ia], bounds[ib])
            state = next_state(state)
            var pick = (state >> 16) % 8
            var mark = make_mark(state)
            var url_pick = pick % 2
            var raw_pick = pick
            var url_list = List[String]()
            url_list.append(String("https://a.test"))
            url_list.append(String(" https://b.test "))
            var color_list = List[String]()
            color_list.append(String("#00ff00"))
            color_list.append(String(" #F0A "))
            color_list.append(String("not-hex"))
            color_list.append(String("#abc"))
            color_list.append(String("#ABCDEF"))
            color_list.append(String("#12345"))
            color_list.append(String("#gg0000"))
            color_list.append(String("#Ab1"))
            if op == 0:
                set_mark(edit, mark)
            elif op == 1:
                remove_mark(edit, mark)
            elif op == 2:
                toggle_mark(edit, mark)
            elif op == 3:
                if pick % 3 == 0:
                    set_link(edit, None)
                else:
                    set_link(edit, Optional[String](url_list[url_pick].copy()))
            elif op == 4:
                if pick % 4 == 0:
                    set_color(edit, None)
                else:
                    set_color(edit, Optional[String](color_list[raw_pick].copy()))
            else:
                set_link(edit, Optional[String](url_list[url_pick].copy()))
                set_color(edit, Optional[String](color_list[raw_pick].copy()))
            emit(case_id, step, edit)
