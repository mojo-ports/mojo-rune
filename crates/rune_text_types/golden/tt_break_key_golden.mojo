# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.engine_types import Alignment, BaseDirection
from rune_text_types.tt_block import Block, CodeBlockLayout
from rune_text_types.tt_break_key import break_key, byte_ordered, directed, elide_key, mix_code_block, mix_line_layouts
from rune_text_types.tt_spec import HangingIndent, LineLayout


def _next(mut state: UInt64) -> UInt64:
    state = state * 6364136223846793005 + 1
    return state


def _float(mut state: UInt64) -> Float32:
    return bitcast[DType.float32](UInt32(_next(state) >> 32))


def main():
    var state = UInt64(44)
    var aligns = [Alignment.Start, Alignment.End, Alignment.Left, Alignment.Center, Alignment.Right, Alignment.Justify]
    var directions = [BaseDirection.Auto, BaseDirection.Ltr, BaseDirection.Rtl]
    for i in range(4096):
        var key = _next(state)
        var a = _float(state)
        var b = _float(state)
        var c = _float(state)
        var p = UInt(_next(state))
        var indents = [
            HangingIndent.NoIndent(), HangingIndent.Points(a), HangingIndent.Chars(UInt32(i)),
            HangingIndent.LeadingWhitespace(UInt8(i % 32)), HangingIndent.Points(-0.0),
        ]
        var code = CodeBlockLayout.default()
        if i % 3 == 0:
            code.pad_x = a
        if i % 5 == 0:
            code.pad_y = b
            code.margin_y = c
        code.line_numbers = i % 7 == 0
        code.digits_override = UInt8(i % 19)
        var blocks = List[Block]()
        if i % 3 != 0:
            blocks = [Block.Bullet(UInt8(i % 11)), Block.Code(), Block.Heading(UInt8(i % 9)), Block.Paragraph()]
        if i % 4 == 0:
            blocks.append(Block.Numbered(UInt8(i % 31)))
            blocks.append(Block.Quote())
            blocks.append(Block.Rule())
        var bspan = Span(blocks)
        var selected = Optional(bspan)
        if i % 2 == 0:
            selected = None
        var width = Optional[Float32](a)
        if i % 2 == 1:
            width = None
        var line = List[LineLayout]()
        if i % 3 == 0:
            line.append(LineLayout.default())
        if i % 5 == 0:
            line.append(LineLayout(a, b, i % 2 == 0))
        line.append(LineLayout.default())
        var align = aligns[i % len(aligns)]
        print(i, directed(key, directions[i % len(directions)]), byte_ordered(key, i % 3 == 0),
              break_key(key, width, align, selected, b if i % 7 == 0 else Float32(0), indents[i % 5]),
              elide_key(key, UInt8(i % 7), p, c, align, selected),
              mix_code_block(key, code, selected), mix_line_layouts(key, Span(line)))
