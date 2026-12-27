# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/block.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import isnan
from std.memory import bitcast
from rune_text_types.tt_block import Block, BlockHasher, CodeBlockLayout, code_digits_for_count, code_run_digits


struct HashTrace(BlockHasher):
    def __init__(out self):
        pass

    def write_isize(mut self, value: Int):
        print("isize", value)

    def write_u8(mut self, value: UInt8):
        print("u8", value)

    def write_u32(mut self, value: UInt32):
        print("u32", value)


def bits(value: Float32) -> UInt32:
    if isnan(value):
        return 0x7FC00000
    return bitcast[DType.uint32](value)


def main():
    var floats = List[Float32]()
    var samples: List[UInt32] = [0x00000000, 0x80000000, 0x3F000000, 0x3F800000, 0xBF800000, 0x411FFFFF, 0x41200000, 0x41500000, 0x42C80000, 0x7F800000, 0xFF800000, 0x7FC00001, 0x00000001, 0x3FA00000, 0x40200000, 0x40A00000]
    for raw in samples:
        floats.append(bitcast[DType.float32](raw))
    var blocks: List[Block] = [Block.default(), Block.Quote(), Block.Code(), Block.Rule()]
    for level in range(256):
        blocks.append(Block.Bullet(UInt8(level)))
        blocks.append(Block.Numbered(UInt8(level)))
        blocks.append(Block.Heading(UInt8(level)))

    var trace = HashTrace()
    for i in range(len(blocks)):
        var block = blocks[i]
        print("block", i, block.kind_bit(), Int(block.is_list()), Int(block.is_heading()), Int(block.is_rule()), Int(block.list_level().or_else(255)), Int(block.heading_level().or_else(255)))
        block.hash_into(trace)
        block.normalize().hash_into(trace)
        block.with_level(UInt8(i % 5)).hash_into(trace)
        for j in range(len(floats)):
            var size = floats[j]
            var scale = floats[(i + j) % len(floats)]
            var pad = block.pad_px(size, scale)
            print("size", bits(block.heading_size(size).or_else(-1)), bits(block.indent_pt(size)), bits(pad[0]), bits(pad[1]))
        for offset in range(5):
            var other = blocks[(i + offset) % len(blocks)]
            print("kind", Int(block.same_kind(other)), Int(block == other))

    for i in range(len(floats) + 1):
        var x: Optional[Float32] = None
        if i < len(floats):
            x = floats[i]
        for j in range(len(floats) + 1):
            var y: Optional[Float32] = None
            if j < len(floats):
                y = floats[j]
            for line_numbers in range(2):
                for k in range(len(floats)):
                    var layout = CodeBlockLayout(x, y, floats[k], Bool(line_numbers), UInt8(i))
                    var scale = floats[(i + j + k) % len(floats)]
                    var size = floats[(i * 3 + j + k) % len(floats)]
                    var tk = floats[(i + 2 * j + k) % len(floats)]
                    var digits = UInt8(j)
                    var geometry = layout.line_geometry(size, scale, digits)
                    var pad = Block.Code().pad_px_with(size, scale, layout, digits)
                    print("layout", i, j, line_numbers, k, Int(layout.is_default()), Int(layout.has_vertical_spacing()), layout.pad_x_bits().or_else(0xFFFFFFFF))
                    print("geometry", bits(geometry.text_x), bits(geometry.right_pad), bits(geometry.number_right_x), bits(geometry.divider_x.or_else(-1)), bits(pad[0]), bits(pad[1]))
                    print("vertical", bits(layout.layout_pad_y_px(scale)), bits(layout.margin_y_px(scale)), bits(layout.paint_pad_y_px(scale, tk)))
                    layout.with_digits(digits).hash_bits(trace)

    var count = UInt(1)
    while count <= UInt.max // 10:
        print("digits", code_digits_for_count(count - 1), code_digits_for_count(count), code_digits_for_count(count + 1))
        count *= 10
    print("digits-max", code_digits_for_count(UInt.max))
    var runs = List[Block](length=202, fill=Block.Code())
    runs[99] = Block.Rule()
    runs[200] = Block.Quote()
    for i in range(len(runs) + 1):
        print("run", i, code_run_digits(Span(runs), UInt(i)))
