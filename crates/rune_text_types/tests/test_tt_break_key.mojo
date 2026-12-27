# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.engine_types import Alignment, BaseDirection
from rune_text_types.tt_block import Block, CodeBlockLayout
from rune_text_types.tt_break_key import break_key, byte_ordered, directed, elide_key, mix_code_block, mix_line_layouts
from rune_text_types.tt_spec import HangingIndent, LineLayout


def test_break_defaults_and_empty_block_presence() raises:
    var blocks = List[Block]()
    var none = Optional(Span(blocks))
    _ = none.take()
    var empty = Optional(Span(blocks))
    var key = UInt64(872)
    assert_equal(break_key(key, None, Alignment.Start, none, -0.0, HangingIndent.Chars(0)), key)
    assert_true(break_key(key, None, Alignment.Start, empty, 0.0, HangingIndent.NoIndent()) != key)
    assert_true(elide_key(key, 0, 0, 20.0, Alignment.Start, none) != elide_key(key, 0, 0, 20.0, Alignment.Start, empty))


def test_line_layout_trims_only_trailing_defaults() raises:
    var active = LineLayout(-10, 3, True)
    var layouts: List[LineLayout] = [active]
    var key = mix_line_layouts(44, Span(layouts))
    layouts.append(LineLayout(-0.0, 0.0, False))
    assert_equal(mix_line_layouts(44, Span(layouts)), key)
    layouts = [LineLayout.default(), active]
    assert_true(mix_line_layouts(44, Span(layouts)) != key)
    layouts.clear()
    assert_equal(mix_line_layouts(44, Span(layouts)), UInt64(44))


def test_code_block_layout_and_direction_salts() raises:
    var code = CodeBlockLayout(None, None, 4.0, True, 3)
    var blocks: List[Block] = [Block.Bullet(1)]
    assert_equal(mix_code_block(44, code, Optional(Span(blocks))), UInt64(44))
    blocks.append(Block.Code())
    assert_true(mix_code_block(44, code, Optional(Span(blocks))) != 44)
    assert_equal(directed(44, BaseDirection.Auto), UInt64(44))
    assert_true(directed(44, BaseDirection.Rtl) != directed(44, BaseDirection.Ltr))
    assert_equal(byte_ordered(byte_ordered(44, True), True), UInt64(44))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
