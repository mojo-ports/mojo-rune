# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/justify.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Eligibility and total-fit helpers for justified paragraph layout."""

from std.collections import List, Optional
from rune_core.tok import Family, TextStyle
from rune_text.engine.breaker.align import (
    FitLine,
    TotalFitConfig,
    TotalFitScratch,
    plan_total_fit_vec,
)
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text_types.engine_types import Alignment, AlignmentOptions, BaseDirection
from rune_text_types.tt_block import Block


comptime BASE_EM: Float32 = 0.125
comptime KEY: UInt64 = 0x6a75_7374_6966_7901


def eligible(
    text: String,
    blocks: List[Block],
    style: TextStyle,
    base: BaseDirection,
) -> Bool:
    if style.family == Family.Mono() or style.family == Family.SystemMono():
        return False
    if base == BaseDirection.Rtl or _contains_tab(text):
        return False
    for i in range(len(blocks)):
        if blocks[i] != Block.Paragraph():
            return False
    return not _contains_rtl(text)


def _contains_rtl(text: String) -> Bool:
    var bytes = text.as_bytes()
    var i = 0
    while i < len(bytes):
        var first = Int(bytes[i])
        var width = 1
        var cp = first
        if first >= 240:
            width = 4
            cp = ((first & 7) << 18) | ((Int(bytes[i + 1]) & 63) << 12) | ((Int(bytes[i + 2]) & 63) << 6) | (Int(bytes[i + 3]) & 63)
        elif first >= 224:
            width = 3
            cp = ((first & 15) << 12) | ((Int(bytes[i + 1]) & 63) << 6) | (Int(bytes[i + 2]) & 63)
        elif first >= 192:
            width = 2
            cp = ((first & 31) << 6) | (Int(bytes[i + 1]) & 63)
        if _is_rtl_scalar(cp):
            return True
        i += width
    return False


def _contains_tab(text: String) -> Bool:
    var bytes = text.as_bytes()
    for i in range(len(bytes)):
        if bytes[i] == UInt8(9):
            return True
    return False


def _is_rtl_scalar(c: Int) -> Bool:
    return (
        (c >= 0x0590 and c <= 0x08FF)
        or (c >= 0xFB1D and c <= 0xFDFF)
        or (c >= 0xFE70 and c <= 0xFEFF)
        or (c >= 0x10800 and c <= 0x10FFF)
        or (c >= 0x1E800 and c <= 0x1EFFF)
        or c == 0x202B
        or c == 0x202E
        or c == 0x2067
    )


def config(base: Float32, no_wrap: List[Tuple[Int, Int]]) -> TotalFitConfig:
    var copied = List[Tuple[Int, Int]]()
    for i in range(len(no_wrap)):
        copied.append(no_wrap[i])
    return TotalFitConfig(base, copied^)


# Mojo has no closures. The Rust `room(para, first)` callback is represented by the
# layout's uniform maximum width and the two resolved indentation values.
def plan(
    shaped: ShapedParagraph,
    text: StringSpan,
    no_wrap: List[Tuple[Int, Int]],
    base: Float32,
    max_width: Optional[Float32],
    first_indent: Float32,
    hanging_indent: Float32,
    mut scratch: TotalFitScratch,
) -> List[Tuple[Tuple[Int, Int], FitLine]]:
    var cfg = config(base, no_wrap)
    return plan_total_fit_vec(
        shaped, text, cfg, max_width, first_indent, hanging_indent, scratch
    )


def alignment(fit: Bool) -> AlignmentOptions:
    var last: Optional[Alignment] = None
    if fit:
        last = Optional[Alignment](Alignment.Justify)
    return AlignmentOptions(False, last)
