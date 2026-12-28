# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/blocks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print per-line blocks after TextEdit::from_parts (mode 0) and new + set_blocks (mode 1),
for the same trace as golden/golden_rich_blocks/src/main.rs."""

from rune_edit.rich_document import RichEdit
from rune_edit.blocks import count_lines
from rune_edit.html_export import Block, BlockKind
from rune_edit.marks import MarkRange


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


def emit(case_id: Int, mode: Int, lines: Int, dense: List[Block]):
    var line = String(case_id) + " " + String(mode) + " " + String(lines)
    for b in dense:
        line += " " + tok(b)
    print(line)


def main():
    var line_text = List[String]()
    line_text.append(String(""))
    line_text.append(String("a"))
    line_text.append(String("bc"))
    line_text.append(String("x y"))
    var state = 777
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
        var lines = count_lines(text)
        # Mode 0: TextEdit::from_parts(text, [], blocks).
        var marks = List[MarkRange]()
        var e1 = RichEdit.from_parts(text.copy(), marks^, blocks.copy())
        emit(case_id, 0, lines, e1.blocks_dense())
        # Mode 1: TextEdit::new(text) then set_blocks(blocks).
        var e2 = RichEdit(text.copy())
        e2.set_blocks(blocks.copy())
        emit(case_id, 1, lines, e2.blocks_dense())
