# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/indent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""First-line and continuation-line indentation resolution for text breaking."""

from std.collections import List, Optional
from std.math import abs, isfinite
from rune_libm.libm_bits import roundf
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text_types.tt_block import Block, CodeBlockLayout
from rune_text_types.tt_direction import paragraph_ranges
from rune_text_types.tt_span import PILL_BOX, is_hidden_size
from rune_text_types.tt_spec import HangingIndent, LineLayout, trim_line_layouts
from rune_text_types.engine_types import InlineBoxKind


def line_layout_at(layouts: List[LineLayout], para_idx: Int) -> LineLayout:
    if para_idx < 0 or para_idx >= len(layouts):
        return LineLayout.default()
    return layouts[para_idx].normalized()


def same_line_layouts(a: List[LineLayout], b: List[LineLayout]) -> Bool:
    var ta = trim_line_layouts(a)
    var tb = trim_line_layouts(b)
    if len(ta) != len(tb):
        return False
    for i in range(len(ta)):
        if ta[i].hash_bits() != tb[i].hash_bits():
            return False
    return True


def resolve_line_box(
    line_layouts: List[LineLayout],
    para_idx: Int,
    line_in_para: Int,
    blk_indent: Float32,
    right_pad: Float32,
    extra_hang: Float32,
    is_rtl: Bool,
    scale: Float32,
    max_width: Optional[Float32],
    layout_max: Float32,
) -> Tuple[Float32, Float32, Bool]:
    var ll = line_layout_at(line_layouts, para_idx)
    var offset = ll.wrap_x if line_in_para != 0 else ll.first_line_x
    var ll_px = indent_px(offset, scale)
    var total_extra = extra_hang + ll_px
    var line_x = blk_indent + (Float32(0.0) if is_rtl else total_extra)
    var line_max: Float32
    if total_extra != 0.0 or ll.nowrap:
        if max_width:
            line_max = max(max_width.value() - blk_indent - right_pad - total_extra, 0.0)
        else:
            line_max = Float32.max_finite
    else:
        if max_width:
            line_max = min(max(max_width.value() - blk_indent - right_pad, 1.0), layout_max)
        else:
            line_max = min(Float32.max_finite, layout_max)
    return (line_x, line_max, ll.nowrap)


def indent_px(text_indent: Float32, scale: Float32) -> Float32:
    if text_indent == 0.0 or not isfinite(text_indent):
        return 0.0
    return roundf(min(max(text_indent * scale, -1e7), 1e7))


union ResolvedHanging(Movable):
    case None
    case Uniform(Float32)
    case PerParagraph(List[Float32])

    def is_none(self) -> Bool:
        match self:
            case ResolvedHanging.None():
                return True
            case _:
                return False

    def uniform(self) -> Optional[Float32]:
        match self:
            case ResolvedHanging.Uniform(value):
                return Optional[Float32](value)
            case _:
                return None

    def for_para(self, para_idx: Int) -> Float32:
        match self:
            case ResolvedHanging.None():
                return 0.0
            case ResolvedHanging.Uniform(value):
                return value
            case ResolvedHanging.PerParagraph(widths):
                if para_idx < 0 or para_idx >= len(widths):
                    return 0.0
                return widths[para_idx]


def resolve_hanging(
    shaped: ShapedParagraph,
    text: String,
    blocks: List[Block],
    code_block: CodeBlockLayout,
    first_indent: Float32,
    hanging: HangingIndent,
    line_layouts: List[LineLayout],
    font_size: Float32,
    scale: Float32,
    max_width: Optional[Float32],
) -> ResolvedHanging:
    if not max_width:
        return ResolvedHanging.None()
    var width = max_width.value()
    match hanging:
        case HangingIndent.NoIndent():
            return ResolvedHanging.None()
        case HangingIndent.Points(points):
            var px = max(indent_px(points, scale), 0.0)
            if px > 0.0:
                return ResolvedHanging.Uniform(px)
            return ResolvedHanging.None()
        case HangingIndent.Chars(chars):
            if chars == 0:
                return ResolvedHanging.None()
            return _resolve_prefix_hanging(
                shaped, text, blocks, code_block, first_indent, line_layouts,
                font_size, scale, width, Int(chars), False,
            )
        case HangingIndent.LeadingWhitespace(extra_cols):
            return _resolve_prefix_hanging(
                shaped, text, blocks, code_block, first_indent, line_layouts,
                font_size, scale, width, -1 - Int(extra_cols), True,
            )


def leading_whitespace_chars(line: String) -> Int:
    var bytes = line.as_bytes()
    var count = 0
    for i in range(len(bytes)):
        if bytes[i] != UInt8(32) and bytes[i] != UInt8(9):
            break
        count += 1
    return count


def _resolve_prefix_hanging(
    shaped: ShapedParagraph,
    text: String,
    blocks: List[Block],
    code_block: CodeBlockLayout,
    first_indent: Float32,
    line_layouts: List[LineLayout],
    font_size: Float32,
    scale: Float32,
    width: Float32,
    prefix_spec: Int,
    half_clamp: Bool,
) -> ResolvedHanging:
    var has_boxes = len(shaped.inline_boxes) > 0
    var para_ranges = paragraph_ranges(text)
    var widths = List[Float32]()
    var have_uniform = False
    var uniform: Float32 = 0.0
    var all_uniform = True
    for para_idx in range(len(para_ranges)):
        var p_start = para_ranges[para_idx][0]
        var p_end = para_ranges[para_idx][1]
        var blk = blocks[para_idx] if para_idx < len(blocks) else Block.Paragraph()
        var digits = UInt8(0)
        if blk == Block.Code() and code_block.line_numbers:
            digits = code_block.digits_override
            if digits == 0:
                digits = _code_run_digits(blocks, para_idx)
        var ll = line_layout_at(line_layouts, para_idx)
        if ll.nowrap:
            widths.append(0.0)
            continue
        var pad = blk.pad_px_with(font_size, scale, code_block, digits)
        var blk_indent = pad[0]
        var right_pad = pad[1]
        var line0_indent = (first_indent if para_idx == 0 else Float32(0.0)) + indent_px(ll.first_line_x, scale)
        var line0_room = max(width - blk_indent - right_pad - line0_indent, 0.0)
        var p_text = String(text[byte=p_start:p_end])
        var prefix_chars = prefix_spec
        if prefix_spec < 0:
            prefix_chars = leading_whitespace_chars(p_text) + (-1 - prefix_spec)
        var adv = _shaped_paragraph_prefix_width(shaped, text, p_start, p_end, prefix_chars)
        var might_wrap = has_boxes or adv[0] > line0_room - 1.0
        if not might_wrap:
            widths.append(0.0)
            continue
        var prefix_w = min(adv[1], line0_room * 0.5) if half_clamp else adv[1]
        widths.append(prefix_w)
        if not have_uniform:
            uniform = prefix_w
            have_uniform = True
        elif abs(prefix_w - uniform) > 1e-3:
            all_uniform = False
    if not have_uniform:
        return ResolvedHanging.None()
    if all_uniform:
        if uniform > 0.0:
            return ResolvedHanging.Uniform(uniform)
        return ResolvedHanging.None()
    return ResolvedHanging.PerParagraph(widths^)


def _code_run_digits(blocks: List[Block], index: Int) -> UInt8:
    if index < 0 or index >= len(blocks) or blocks[index] != Block.Code():
        return 2
    var start = index
    while start > 0 and blocks[start - 1] == Block.Code():
        start -= 1
    var end = index + 1
    while end < len(blocks) and blocks[end] == Block.Code():
        end += 1
    var count = end - start
    var digits = UInt8(2)
    while count >= 10:
        count //= 10
        digits += 1
    return digits


def _shaped_paragraph_prefix_width(
    shaped: ShapedParagraph,
    text: String,
    p_start: Int,
    p_end: Int,
    prefix_chars: Int,
) -> Tuple[Float32, Float32]:
    if p_start >= p_end:
        return (0.0, 0.0)
    var bytes = text.as_bytes()
    if p_end > len(bytes):
        return (0.0, 0.0)
    var slice_end = p_end
    while slice_end > p_start and (bytes[slice_end - 1] == 10 or bytes[slice_end - 1] == 13):
        slice_end -= 1
    var scalar_count = 0
    var cutoff = slice_end
    var pos = p_start
    while pos < slice_end:
        var b = bytes[pos]
        var width = 1
        var cp = Int(b)
        if b >= 240:
            width = 4
            cp = ((Int(b) & 7) << 18) | ((Int(bytes[pos + 1]) & 63) << 12) | ((Int(bytes[pos + 2]) & 63) << 6) | (Int(bytes[pos + 3]) & 63)
        elif b >= 224:
            width = 3
            cp = ((Int(b) & 15) << 12) | ((Int(bytes[pos + 1]) & 63) << 6) | (Int(bytes[pos + 2]) & 63)
        elif b >= 192:
            width = 2
            cp = ((Int(b) & 31) << 6) | (Int(bytes[pos + 1]) & 63)
        if cp != 0x2066 and cp != 0x2067 and cp != 0x2068 and cp != 0x2069:
            if scalar_count == prefix_chars:
                cutoff = pos
                break
            scalar_count += 1
        pos += width

    var total: Float32 = 0.0
    var trailing_ws: Float32 = 0.0
    var prefix: Float32 = 0.0
    for ri in range(len(shaped.runs)):
        var run = shaped.runs[ri]
        var rr = run.byte_range()
        var run_start = Int(rr[0])
        var run_end = Int(rr[1])
        if run_end <= p_start or run_start >= p_end:
            continue
        var hidden = is_hidden_size(run.font_size)
        var cr = run.cluster_range()
        for ci in range(Int(cr[0]), Int(cr[1])):
            var cluster = shaped.clusters[ci]
            if cluster.is_hard_line_break():
                continue
            var bs = Int(cluster.byte_start)
            if bs < p_start or bs >= p_end:
                continue
            total += cluster.advance
            if cluster.whitespace().is_whitespace():
                trailing_ws += cluster.advance
            else:
                trailing_ws = 0.0
            if not hidden and bs < cutoff:
                prefix += cluster.advance
    for bi in range(len(shaped.inline_boxes)):
        var ib = shaped.inline_boxes[bi].inline_box
        if ib.kind != InlineBoxKind.InFlow:
            continue
        var trailing_pill = (ib.id & PILL_BOX) != 0 and (ib.id & 1) != 0
        var in_para = (ib.index > p_start and ib.index <= p_end) if trailing_pill else (ib.index >= p_start and ib.index < p_end)
        if not in_para:
            continue
        total += ib.width
        trailing_ws = 0.0
        var inside_prefix = (ib.index > p_start and ib.index <= cutoff) if trailing_pill else ib.index < cutoff
        if inside_prefix:
            prefix += ib.width
    var trimmed = max(total - trailing_ws, 0.0)
    var clamped = min(max(prefix, 0.0), 1e7) if isfinite(prefix) else Float32(0.0)
    return (trimmed, clamped)
