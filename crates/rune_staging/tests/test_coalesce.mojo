# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/coalesce_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Upstream has 8 tests. Here:
# - 1 pure test: checked_texture_write_layout_handles_block_formats_and_padded_u32_overflow
#   (texture write layout and copy-row geometry checks, no Device, Queue or Staging). Ported as-is.
# Markers (each one needs a rune_gpu Device and Queue, and Staging write paths that go through the
# rune_gpu direct hook registry, which is not ported yet):
# - contiguous_buffer_writes_coalesce_into_single_pending_copy: needs Device, Queue, Staging::write_buffer.
# - non_contiguous_or_interleaved_writes_do_not_coalesce: needs Device, Queue, Staging::write_buffer.
# - write_batch_matches_individual_write_buffer_pending_and_readback_bit_for_bit: needs Device, Queue, readback.
# - write_batch_handles_chunk_rollover_identically_to_write_buffer: needs Device, Queue, chunk rollover on GPU buffers.
# - cpu_heap_bytes_tracks_bookkeeping_separately_from_gpu_logical_chunks: nested mod, needs Device, Queue.
# - record_holds_active_chunks_across_max_pending_and_tracks_recorded_textures: needs Device, Queue, CommandEncoder.
# - try_copy_texture_rows_rejects_zero_and_oversized_rows: needs Device, Queue, Staging::try_copy_texture_rows.
from std.testing import TestSuite, assert_true, assert_equal
from rune_gpu.gpu_format import TextureFormat, AstcBlock, AstcChannel
from rune_gpu.gpu_types import COPY_BYTES_PER_ROW_ALIGNMENT
from rune_staging.direct import (
    TextureWriteLayout,
    checked_copy_texture_rows_geometry,
    checked_texture_rows_height,
    checked_texture_write_layout,
)


def _expect_layout(
    got: Optional[TextureWriteLayout],
    row_bytes: UInt32,
    padded: UInt32,
    block_rows: UInt32,
    byte_len: Int,
    staged: UInt64,
    label: String,
) raises:
    if not got:
        raise Error("expected a layout, got None: " + label)
    var v = got.value()
    assert_equal(v.row_bytes, row_bytes, label)
    assert_equal(v.padded_bytes_per_row, padded, label)
    assert_equal(v.block_rows, block_rows, label)
    assert_equal(v.byte_len, byte_len, label)
    assert_equal(v.staged_size, staged, label)


def test_checked_texture_write_layout_handles_block_formats_and_padded_u32_overflow() raises:
    # Zero dimensions and zero-sized textures are rejected.
    assert_true(not checked_texture_write_layout(TextureFormat.Rgba8Unorm(), 16, 16, 0, 0, 0, 4))
    assert_true(not checked_texture_write_layout(TextureFormat.Rgba8Unorm(), 16, 16, 0, 0, 4, 0))
    assert_true(not checked_texture_write_layout(TextureFormat.Rgba8Unorm(), 0, 16, 0, 0, 1, 1))
    assert_true(not checked_texture_write_layout(TextureFormat.Rgba8Unorm(), 16, 0, 0, 0, 1, 1))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, 0, 0, 4))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, 0, 4, 0))
    assert_true(not checked_texture_rows_height(TextureFormat.Rgba8Unorm(), 0, 64))

    # Formats without a single block copy size are rejected.
    var no_block_size = List[TextureFormat]()
    no_block_size.append(TextureFormat.Depth24Plus())
    no_block_size.append(TextureFormat.Depth24PlusStencil8())
    no_block_size.append(TextureFormat.Depth32FloatStencil8())
    no_block_size.append(TextureFormat.NV12())
    no_block_size.append(TextureFormat.P010())
    for i in range(len(no_block_size)):
        var fmt = no_block_size[i].copy()
        assert_true(not checked_texture_write_layout(fmt, 16, 16, 0, 0, 4, 4), "no block size, write")
        assert_true(not checked_texture_rows_height(fmt, 16, 256), "no block size, rows")

    # Uncompressed RGBA8 layout matches tight row bytes and 256-byte padded row stride.
    _expect_layout(
        checked_texture_write_layout(TextureFormat.Rgba8Unorm(), 32, 16, 2, 3, 13, 7),
        52,
        COPY_BYTES_PER_ROW_ALIGNMENT,
        7,
        364,
        7 * UInt64(COPY_BYTES_PER_ROW_ALIGNMENT),
        "rgba8 13x7",
    )

    # BC1 (4x4 blocks, 8 bytes/block): block counts drive row bytes, block rows, and staging size.
    _expect_layout(
        checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 4, 8, 8, 8),
        16,
        COPY_BYTES_PER_ROW_ALIGNMENT,
        2,
        32,
        2 * UInt64(COPY_BYTES_PER_ROW_ALIGNMENT),
        "bc1 8x8 at 4,8",
    )
    var u32_max_m3 = UInt32(0xFFFF_FFFC)
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 2, 0, 8, 8))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, 2, 8, 8))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, 0, 6, 8))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, 0, 8, 6))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 12, 0, 8, 4))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, 12, 4, 8))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, u32_max_m3, 0, 4, 4))
    assert_true(not checked_texture_write_layout(TextureFormat.Bc1RgbaUnorm(), 16, 16, 0, u32_max_m3, 4, 4))
    var bc1_rows_zero = checked_texture_rows_height(TextureFormat.Bc1RgbaUnorm(), 8, 0)
    assert_true(not bc1_rows_zero)
    assert_true(not checked_texture_rows_height(TextureFormat.Bc1RgbaUnorm(), 8, 15))
    assert_equal(checked_texture_rows_height(TextureFormat.Bc1RgbaUnorm(), 8, 16).value(), 4)
    assert_equal(checked_texture_rows_height(TextureFormat.Bc1RgbaUnorm(), 8, 40).value(), 8)
    assert_true(not checked_texture_rows_height(TextureFormat.Bc1RgbaUnorm(), 6, 32))

    # Copy-row geometry rejects misaligned, zero-sized, out-of-bounds, and incompatible formats.
    var bc1 = TextureFormat.Bc1RgbaUnorm()
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 8, 1))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 2, 0, 8, 4))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 2, 8, 4))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 6, 4))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 0, 4))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 8, 0))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 12, 4))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 8, 12))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, u32_max_m3, 0, 8, 4))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, u32_max_m3, 8, 4))
    assert_true(
        not checked_copy_texture_rows_geometry(bc1, TextureFormat.Rgba8Unorm(), 8, 8, 8, 8, 0, 0, 8, 4)
    )
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 4, 8, 8, 0, 0, 8, 8))
    assert_true(not checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 4, 0, 0, 8, 8))
    assert_true(checked_copy_texture_rows_geometry(bc1, bc1, 8, 8, 8, 8, 0, 0, 8, 4))
    assert_true(
        checked_copy_texture_rows_geometry(bc1, TextureFormat.Bc1RgbaUnormSrgb(), 8, 8, 8, 8, 0, 4, 8, 4)
    )

    # BC7 (4x4 blocks, 16 bytes/block) when row_bytes is already 256-byte aligned.
    _expect_layout(
        checked_texture_write_layout(TextureFormat.Bc7RgbaUnorm(), 128, 8, 0, 0, 64, 8),
        256,
        256,
        2,
        512,
        512,
        "bc7 64x8",
    )

    # Non-square ASTC 5x4 (16 bytes/block).
    var astc = TextureFormat.Astc(AstcBlock.B5x4, AstcChannel.Unorm)
    _expect_layout(
        checked_texture_write_layout(astc, 20, 16, 5, 4, 10, 8),
        32,
        COPY_BYTES_PER_ROW_ALIGNMENT,
        2,
        64,
        2 * UInt64(COPY_BYTES_PER_ROW_ALIGNMENT),
        "astc 5x4 10x8",
    )
    assert_true(not checked_texture_write_layout(astc, 20, 16, 4, 4, 10, 8))
    assert_true(not checked_texture_write_layout(astc, 20, 16, 5, 5, 10, 8))
    assert_true(not checked_texture_write_layout(astc, 20, 16, 0, 0, 8, 8))
    assert_true(not checked_texture_write_layout(astc, 20, 16, 0, 0, 10, 6))
    assert_equal(checked_texture_rows_height(astc, 10, 64).value(), 8)

    # Padded stride right at the largest u32 multiple of 256 succeeds; one texel wider overflows u32.
    var max_aligned_rgba_w = UInt32(1073741760)  # (u32::MAX / 256) * (256 / 4)
    _expect_layout(
        checked_texture_write_layout(
            TextureFormat.Rgba8Unorm(), max_aligned_rgba_w, 1, 0, 0, max_aligned_rgba_w, 1
        ),
        0xFFFF_FF00,
        0xFFFF_FF00,
        1,
        0xFFFF_FF00,
        UInt64(0xFFFF_FF00),
        "rgba8 max aligned",
    )
    var over_padded_w = max_aligned_rgba_w + 1
    assert_true(
        not checked_texture_write_layout(TextureFormat.Rgba8Unorm(), over_padded_w, 1, 0, 0, over_padded_w, 1)
    )
    assert_true(not checked_texture_write_layout(TextureFormat.R8Unorm(), 0xFFFF_FF01, 1, 0, 0, 0xFFFF_FF01, 1))
    var over_row_w = UInt32(0x4000_0000)  # (u32::MAX / 4) + 1
    assert_true(not checked_texture_write_layout(TextureFormat.Rgba8Unorm(), over_row_w, 1, 0, 0, over_row_w, 1))

    # 64-bit target: a row count near usize::MAX overflows the u32 block-row count.
    assert_true(not checked_texture_rows_height(TextureFormat.Bc1RgbaUnorm(), 4, 9223372036854775807))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
