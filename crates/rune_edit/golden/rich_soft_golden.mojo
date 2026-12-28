# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/marks.rs (soft breaks)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print soft breaks and per-line blocks after from_parts and set_soft_breaks, matching golden_rich_soft."""

from rune_edit.blocks import count_lines
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MarkRange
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


def next_state(state: Int) -> Int:
    return (state * 1664525 + 1013904223) & 0xFFFFFFFF


def emit(case_id: Int, step: Int, edit: RichEdit):
    var line = String(case_id) + " " + String(step) + " " + String(len(edit.soft_breaks))
    for s in edit.soft_breaks:
        line += " " + String(s)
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
    var state = 991
    for case_id in range(400):
        state = next_state(state)
        var nlines = 1 + ((state >> 16) % 4)
        var text = String("")
        for i in range(nlines):
            state = next_state(state)
            if i > 0:
                text += "\n"
            text += line_text[(state >> 16) % 4]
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
        state = next_state(state)
        var nsoft = (state >> 16) % 6
        var softs = List[Int]()
        for _ in range(nsoft):
            state = next_state(state)
            softs.append((state >> 16) % 6)
        var edit = RichEdit.from_parts(text.copy(), List[MarkRange](), blocks.copy()).with_soft_breaks(softs.copy())
        emit(case_id, 0, edit)
        state = next_state(state)
        var nsoft2 = (state >> 16) % 6
        var softs2 = List[Int]()
        for _ in range(nsoft2):
            state = next_state(state)
            softs2.append((state >> 16) % 6)
        edit.set_soft_breaks(softs2)
        emit(case_id, 1, edit)
