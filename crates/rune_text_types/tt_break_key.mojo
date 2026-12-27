# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-cryptographic cache keys for paragraph breaking and truncation."""
from std.memory import bitcast
from rune_text_types.engine_types import Alignment, BaseDirection
from rune_text_types.tt_block import Block, BlockHasher, CodeBlockLayout
from rune_text_types.tt_run_hash import KeyHasher
from rune_text_types.tt_spec import HangingIndent, LineLayout


@fieldwise_init
struct _BlockKeyWriter(BlockHasher):
    var hasher: KeyHasher

    def write_isize(mut self, value: Int):
        self.hasher.write_u64(UInt64(value))

    def write_u8(mut self, value: UInt8):
        self.hasher.write_u64(UInt64(value))

    def write_u32(mut self, value: UInt32):
        self.hasher.write_u64(UInt64(value))

    def write_blocks(mut self, blocks: Span[Block, _]):
        self.hasher.write_u64(UInt64(len(blocks)))
        for block in blocks:
            block.hash_into(self)


def _alignment_tag(align: Alignment) -> UInt64:
    match align:
        case Alignment.Start:
            return 0
        case Alignment.End:
            return 1
        case Alignment.Left:
            return 2
        case Alignment.Center:
            return 3
        case Alignment.Right:
            return 4
        case Alignment.Justify:
            return 5


def _bits(value: Float32) -> UInt64:
    return UInt64(bitcast[DType.uint32](value))


def directed(key: UInt64, base: BaseDirection) -> UInt64:
    match base:
        case BaseDirection.Auto:
            return key
        case BaseDirection.Rtl:
            return key ^ 0x6A09_E667_F3BC_C909
        case BaseDirection.Ltr:
            return key ^ 0xBB67_AE85_84CA_A73B


def byte_ordered(key: UInt64, byte_order: Bool) -> UInt64:
    return key ^ 0x510E_527F_ADE6_82D1 if byte_order else key


def break_key(
    shape: UInt64, max_width: Optional[Float32], align: Alignment,
    blocks: Optional[Span[Block, _]], text_indent: Float32, hanging_indent: HangingIndent,
) -> UInt64:
    var hang = hanging_indent.hash_bits()
    var has_hang = hang[0] != 0 or hang[1] != 0
    var has_indent = text_indent != 0.0
    if not max_width and align == Alignment.Start and not blocks and not has_indent and not has_hang:
        return shape
    var width = (_bits(max_width.value()) | (UInt64(1) << 32)) if max_width else UInt64(0)
    var flags = (_alignment_tag(align) << 33) | (UInt64(Bool(blocks)) << 37)
    flags |= (UInt64(has_indent) << 38) | (UInt64(has_hang) << 39)
    var writer = _BlockKeyWriter(KeyHasher.from_state(shape))
    writer.hasher.write_u64(width | flags)
    if blocks:
        writer.write_blocks(blocks.value())
    if has_indent:
        writer.hasher.write_u64(_bits(text_indent))
    if has_hang:
        writer.hasher.write_u64(UInt64(hang[0]) | (UInt64(hang[1]) << 8))
    return writer.hasher.finish()


def mix_line_layouts(key: UInt64, layouts: Span[LineLayout, _]) -> UInt64:
    var end = len(layouts)
    while end > 0 and layouts[end - 1].is_default():
        end -= 1
    if end == 0:
        return key
    var hasher = KeyHasher()
    hasher.write_u64(key)
    hasher.write_u64(0x6C69_6E65_6C61_796F)
    hasher.write_u64(UInt64(end))
    for i in range(end):
        var layout = layouts[i].hash_bits()
        hasher.write_u64(UInt64(layout[0]))
        hasher.write_u64(UInt64(layout[1]))
        hasher.write_u64(UInt64(layout[2]))
    return hasher.finish()


def mix_code_block(key: UInt64, code: CodeBlockLayout, blocks: Optional[Span[Block, _]]) -> UInt64:
    if code.is_default() or not blocks:
        return key
    for block in blocks.value():
        if block == Block.Code():
            var writer = _BlockKeyWriter(KeyHasher())
            writer.hasher.write_u64(key)
            writer.hasher.write_u64(0x636F_6465_626C_6B01)
            code.hash_bits(writer)
            return writer.hasher.finish()
    return key


def elide_key(
    shape: UInt64, mode: UInt8, param: UInt, max_width: Float32, align: Alignment,
    blocks: Optional[Span[Block, _]],
) -> UInt64:
    var writer = _BlockKeyWriter(KeyHasher())
    writer.hasher.write_u64(shape)
    writer.hasher.write_u64(UInt64(mode))
    writer.hasher.write_u64(UInt64(param))
    writer.hasher.write_u64(_bits(max_width))
    writer.hasher.write_u64(_alignment_tag(align))
    writer.write_isize(Int(Bool(blocks)))
    if blocks:
        writer.write_blocks(blocks.value())
    return writer.hasher.finish()
