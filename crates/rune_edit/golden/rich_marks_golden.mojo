# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/marks/normalize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print canonical marks after from_parts and set_marks, matching golden_rich_marks."""

from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import Mark, MarkRange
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
    if m.kind == 6:
        return "6:" + m.value
    if m.kind == 7:
        return "7:" + m.value
    return String(m.kind)


def next_state(state: Int) -> Int:
    return (state * 1664525 + 1013904223) & 0xFFFFFFFF


def gen_marks(mut state: Int, text_len: Int) -> List[MarkRange]:
    var link_urls = List[String]()
    link_urls.append(String("https://a.test"))
    link_urls.append(String("https://b.test"))
    var pill_ids = List[String]()
    pill_ids.append(String("p1"))
    pill_ids.append(String("p2"))
    pill_ids.append(String("tail"))
    var colors = List[String]()
    colors.append(String("#00ff00"))
    colors.append(String(" #F0A "))
    colors.append(String("not-hex"))
    colors.append(String("#abc"))
    colors.append(String("#ABCDEF"))
    colors.append(String("#12345"))
    colors.append(String("#gg0000"))
    colors.append(String("#Ab1"))
    var out = List[MarkRange]()
    state = next_state(state)
    var n = (state >> 16) % 7
    for _ in range(n):
        state = next_state(state)
        var kind = (state >> 16) % 8
        state = next_state(state)
        var start = (state >> 16) % (text_len + 3)
        state = next_state(state)
        var end = start + (state >> 16) % 5
        state = next_state(state)
        var pick = (state >> 16) % 8
        var mark = Mark(kind)
        if kind == 5:
            mark = Mark(kind, link_urls[pick % 2].copy())
        elif kind == 6:
            mark = Mark(kind, pill_ids[pick % 3].copy())
        elif kind == 7:
            mark = Mark(kind, colors[pick].copy())
        out.append(MarkRange(start, end, mark^))
    return out^


def emit(case_id: Int, mode: Int, edit: RichEdit):
    var line = String(case_id) + " " + String(mode) + " " + String(len(edit.marks))
    for i in range(len(edit.marks)):
        line += " " + String(edit.marks[i].start) + "-" + String(edit.marks[i].end) + "-" + mark_tok(edit.marks[i].mark)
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
    var state = 4321
    for case_id in range(4000):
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
        var marks2 = gen_marks(state, text.byte_length())
        var edit2 = RichEdit(text.copy())
        edit2.set_blocks(blocks.copy())
        edit2.set_marks(marks2^)
        emit(case_id, 1, edit2)
