# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/block.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_block import Block, CodeBlockLayout, code_digits_for_count, code_run_digits


def test_levels_and_kind_bits() raises:
    var heading = Block.Heading(255)
    assert_equal(heading.heading_level().value(), UInt8(6))
    assert_true(heading.same_kind(Block.Heading(6)))
    assert_false(heading == Block.Heading(6))
    assert_false(heading.same_kind(Block.Heading(5)))
    assert_true(heading.with_level(0) == heading)
    assert_true(heading.normalize() == Block.Heading(6))
    assert_equal(heading.kind_bit(), UInt16(1 << 10))
    assert_equal(Block.Rule().kind_bit(), UInt16(1 << 11))
    var bullet = Block.Bullet(255)
    assert_equal(bullet.list_level().value(), UInt8(255))
    assert_true(bullet.normalize() == Block.Bullet(3))
    assert_true(bullet.same_kind(Block.Bullet(0)))
    assert_false(bullet.same_kind(Block.Numbered(3)))


def test_heading_and_paragraph_padding() raises:
    assert_equal(Block.Heading(0).heading_size(7.0).value(), Float32(11.0))
    assert_equal(Block.Heading(3).heading_size(-10.0).value(), Float32(1.0))
    assert_false(Bool(Block.Paragraph().heading_size(12.0)))
    assert_equal(Block.Bullet(3).indent_pt(10.0), Float32(72.0))
    assert_equal(Block.Quote().indent_pt(10.0), Float32(14.0))
    var code = Block.Code().pad_px(14.0, 1.5)
    assert_equal(code[0], Float32(17.0))
    assert_equal(code[1], Float32(17.0))


def test_code_geometry_and_vertical_spacing() raises:
    var default = CodeBlockLayout.default()
    assert_true(default.with_digits(4).is_default())
    assert_equal(default.paint_pad_y_px(1.25, 1.0), Float32(3.0))
    assert_equal(default.paint_pad_y_px(1.25, 0.5), Float32(1.25))
    var layout = CodeBlockLayout(Float32(3.0), Float32(1.25), 2.5, True, 8)
    assert_true(layout.has_vertical_spacing())
    assert_equal(layout.layout_pad_y_px(2.0), Float32(3.0))
    assert_equal(layout.margin_y_px(2.0), Float32(5.0))
    var geometry = layout.line_geometry(10.0, 2.0, 1)
    assert_equal(geometry.right_pad, Float32(6.0))
    assert_equal(geometry.number_right_x, Float32(32.0))
    assert_equal(geometry.divider_x.value(), Float32(44.0))
    assert_equal(geometry.text_x, Float32(62.0))
    var padding = Block.Code().pad_px_with(10.0, 2.0, layout, 1)
    assert_equal(padding[0], geometry.text_x)
    assert_equal(padding[1], geometry.right_pad)


def test_unusual_float_inputs() raises:
    var layout = CodeBlockLayout(inf[DType.float32](), nan[DType.float32](), inf[DType.float32](), False, 0)
    assert_true(layout.has_vertical_spacing())
    assert_false(layout == layout)
    assert_equal(layout.line_geometry(16.0, 1.0, 2).text_x, Float32(0.0))
    assert_equal(layout.layout_pad_y_px(2.0), Float32(0.0))
    assert_equal(layout.paint_pad_y_px(2.0, 1.0), Float32(0.0))
    assert_equal(layout.margin_y_px(2.0), Float32(0.0))
    assert_equal(CodeBlockLayout(Float32(-0.0), None, 0.0, False, 0).pad_x_bits().value(), UInt32(0))
    assert_false(Bool(CodeBlockLayout.default().pad_x_bits()))


def test_code_run_digits() raises:
    var blocks = List[Block](length=202, fill=Block.Code())
    blocks[99] = Block.Rule()
    blocks[200] = Block.Quote()
    assert_equal(code_run_digits(Span(blocks), 0), UInt8(2))
    assert_equal(code_run_digits(Span(blocks), 99), UInt8(2))
    assert_equal(code_run_digits(Span(blocks), 100), UInt8(3))
    assert_equal(code_run_digits(Span(blocks), 199), UInt8(3))
    assert_equal(code_run_digits(Span(blocks), 201), UInt8(2))
    assert_equal(code_run_digits(Span(blocks), UInt.max), UInt8(2))
    assert_equal(code_digits_for_count(0), UInt8(2))
    assert_equal(code_digits_for_count(1000), UInt8(4))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
