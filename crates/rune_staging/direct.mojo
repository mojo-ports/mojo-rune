# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Deviations (single-threaded port, no GPU in this slice):
# - Only the pure part of direct.rs is ported here: `RowTransform`, the row transform and packing
#   (`transform_bytes`, `pack_rows_transformed`), the strip streaming (`StripStream` replaces the
#   Rust `stream_transformed_strips(.., emit)` closure), and the texture layout checks
#   (`checked_texture_rows_height`, `checked_texture_write_layout`,
#   `checked_copy_texture_rows_geometry`). They take `rune_gpu.gpu_format.TextureFormat`.
# - Rust `RowTransform` is a `UInt8` tag (`ROW_COPY`, `ROW_SWAP_RB`, `ROW_FORCE_ALPHA`,
#   `ROW_SWAP_RB_FORCE_ALPHA`). Mojo 1.3 has no closures, so `stream_transformed_strips` becomes a
#   cursor: `next_strip()` fills the current strip, and `accept()` commits it. A caller that stops
#   without `accept()` gets the same count as Rust's `emit` returning `false`.
# - The Rust `TRANSFORM_CHUNK_BYTES` stack chunking in `pack_rows_transformed` is dropped. It only
#   bounds the stack scratch, and its 4096-byte chunks are pixel-aligned, so the output bytes are
#   identical to transforming a whole row at once.
# - For a non-Copy transform, a trailing partial pixel (`n % 4 != 0`) is copied unchanged. Rust
#   leaves those destination bytes untouched; callers already require `row_bytes % 4 == 0`.
# - Rust `usize` sizes and offsets are `Int` here, `u32`/`u64` texture sizes keep their Rust types.
# - Rust `checked_*` u32 overflow is checked against `U32_MAX` on `UInt64` products.
# - Deferred to slice 5 (lib.mojo, needs `Staging`, `Inner`, `Pending`, `Dst`, `TEX_OFFSET_ALIGN`):
#   the `impl Inner` helpers (`has_pending_texture`, `note_recorded_textures`) and the `impl
#   Staging` methods (`write_texture_rows`, `write_texture_rect`, `write_texture_rect_strided`,
#   `stage_texture_rect_strided`, `try_copy_texture_rows`, `copy_texture_rows`, `write_texture_wasm`).
#   Mojo cannot add methods to a struct from another module, so they move with `Staging`.
#   Also deferred: the `rune_gpu::direct` hook registry (`Direct*`, `set_direct*`, function-pointer
#   slots) and `write_row_to_view` (needs `WriteOnly` views).
# - Tests in tests/test_coalesce.mojo (upstream coalesce_tests.rs, 8 tests) all need a Device and
#   `Staging`, so no test file is written for them in this slice; slice 5 owns them.
"""Row transform, row packing, strip streaming, and texture write layout checks for staging."""

from rune_gpu.gpu_format import TextureFormat
from rune_staging.rows import ROW_ALIGN

comptime STACK_STRIP_BYTES: Int = 16 * 1024

comptime ROW_COPY: UInt8 = 0
comptime ROW_SWAP_RB: UInt8 = 1
comptime ROW_FORCE_ALPHA: UInt8 = 2
comptime ROW_SWAP_RB_FORCE_ALPHA: UInt8 = 3

comptime U32_MAX: UInt64 = 0xFFFFFFFF


def transform_bytes(
    src: List[UInt8], src_off: Int, mut out: List[UInt8], n: Int, transform: UInt8
):
    """Appends `n` bytes of `src` from `src_off` to `out`, applying `transform` per 4-byte pixel."""
    if transform == ROW_COPY:
        for i in range(n):
            out.append(src[src_off + i])
        return
    var full = n // 4
    for p in range(full):
        var o = src_off + 4 * p
        var c0 = src[o]
        var c1 = src[o + 1]
        var c2 = src[o + 2]
        var c3 = src[o + 3]
        if transform == ROW_SWAP_RB:
            out.append(c2)
            out.append(c1)
            out.append(c0)
            out.append(c3)
        elif transform == ROW_FORCE_ALPHA:
            out.append(c0)
            out.append(c1)
            out.append(c2)
            out.append(UInt8(255))
        else:
            out.append(c2)
            out.append(c1)
            out.append(c0)
            out.append(UInt8(255))
    for i in range(full * 4, n):
        out.append(src[src_off + i])


def pack_rows_transformed(
    mut out: List[UInt8],
    data: List[UInt8],
    src_stride: Int,
    row_bytes: Int,
    rows: Int,
    transform: UInt8,
):
    """Packs `rows` rows of `row_bytes` (separated by `src_stride`) from `data` into `out`,
    clearing `out` first. Inter-row padding is never read."""
    out.clear()
    if rows == 0 or row_bytes == 0:
        return
    for r in range(rows):
        transform_bytes(data, r * src_stride, out, row_bytes, transform)


def _strip_rows_for(row_bytes: Int, rows: Int) -> Int:
    """Rows per strip: as many as fit in the stack budget (at least 1), capped at `rows`."""
    if rows == 0 or row_bytes == 0:
        return 0
    if row_bytes <= STACK_STRIP_BYTES:
        return min(STACK_STRIP_BYTES // row_bytes, rows)
    return 1


struct StripStream(Copyable, Movable):
    """Cursor form of Rust `stream_transformed_strips`.

    `next_strip()` packs the next strip (at most `STACK_STRIP_BYTES` of rows, or one row when a row
    is wider) into `strip`, with `chunk_h` rows starting at row `written_rows`. Call `accept()` once
    the strip is consumed. Rust's `emit` returning `false` is "stop without `accept()`". `written_rows`
    is the accepted row count, the value Rust returns.
    """

    var data: List[UInt8]
    var src_stride: Int
    var row_bytes: Int
    var rows: Int
    var transform: UInt8
    var strip_rows: Int
    var written_rows: Int
    var chunk_h: Int
    var strip: List[UInt8]

    def __init__(
        out self,
        var data: List[UInt8],
        src_stride: Int,
        row_bytes: Int,
        rows: Int,
        transform: UInt8,
    ):
        self.data = data^
        self.src_stride = src_stride
        self.row_bytes = row_bytes
        self.rows = rows
        self.transform = transform
        self.strip_rows = _strip_rows_for(row_bytes, rows)
        self.written_rows = 0
        self.chunk_h = 0
        self.strip = List[UInt8]()

    def next_strip(mut self) -> Bool:
        """Packs the next strip into `strip`. False when nothing is left to emit."""
        if self.strip_rows == 0 or self.written_rows >= self.rows:
            return False
        self.chunk_h = min(self.rows - self.written_rows, self.strip_rows)
        self.strip.clear()
        for r in range(self.chunk_h):
            transform_bytes(
                self.data,
                (self.written_rows + r) * self.src_stride,
                self.strip,
                self.row_bytes,
                self.transform,
            )
        return True

    def accept(mut self):
        """Commits the strip packed by the last `next_strip()`."""
        self.written_rows += self.chunk_h


def _checked_u32(v: UInt64) -> Optional[UInt32]:
    if v > U32_MAX:
        return None
    return Optional[UInt32](UInt32(v))


def checked_texture_rows_height(
    format: TextureFormat, tex_width: UInt32, rows_len: Int
) -> Optional[UInt32]:
    """Texel height covered by the whole block rows in `rows_len` bytes for a full-width write, or
    None when the format has no single block copy size, `tex_width` is zero or block-misaligned, or
    no non-zero block-row count fits."""
    if tex_width == 0:
        return None
    var bcs = format.block_copy_size(None)
    if not bcs:
        return None
    var block_bytes = UInt64(bcs.value())
    var dims = format.block_dimensions()
    var block_w = UInt64(dims[0])
    var block_h = UInt64(dims[1])
    if block_bytes == 0 or block_w == 0 or block_h == 0 or UInt64(tex_width) % block_w != 0:
        return None
    var row_bytes = UInt64(tex_width) // block_w * block_bytes
    var rb = _checked_u32(row_bytes)
    if not rb:
        return None
    var row_bytes_int = Int(rb.value())
    var block_rows = UInt64(rows_len // row_bytes_int)
    if block_rows == 0 or block_rows > U32_MAX:
        return None
    return _checked_u32(block_rows * block_h)


struct TextureWriteLayout(Copyable, ImplicitlyCopyable):
    """Validated byte geometry for staging a 2D texture rectangle (Rust `TextureWriteLayout`)."""

    var row_bytes: UInt32
    var padded_bytes_per_row: UInt32
    var block_rows: UInt32
    var byte_len: Int
    var staged_size: UInt64

    def __init__(
        out self,
        row_bytes: UInt32,
        padded_bytes_per_row: UInt32,
        block_rows: UInt32,
        byte_len: Int,
        staged_size: UInt64,
    ):
        self.row_bytes = row_bytes
        self.padded_bytes_per_row = padded_bytes_per_row
        self.block_rows = block_rows
        self.byte_len = byte_len
        self.staged_size = staged_size


def checked_texture_write_layout(
    format: TextureFormat,
    tex_width: UInt32,
    tex_height: UInt32,
    x: UInt32,
    y: UInt32,
    width: UInt32,
    height: UInt32,
) -> Optional[TextureWriteLayout]:
    """Tight and `ROW_ALIGN`-padded staging layout for a `width x height` rectangle at `(x, y)` in a
    `tex_width x tex_height` mip-0 texture of `format`. None for formats without a single block
    copy size, zero dimensions, block-misaligned origin or extent, out-of-bounds rectangles, or a
    padded row stride above `u32::MAX`."""
    if width == 0 or height == 0:
        return None
    var bcs = format.block_copy_size(None)
    if not bcs:
        return None
    var block_bytes = UInt64(bcs.value())
    var dims = format.block_dimensions()
    var block_w = UInt64(dims[0])
    var block_h = UInt64(dims[1])
    if block_bytes == 0 or block_w == 0 or block_h == 0:
        return None
    var xw = UInt64(x)
    var yw = UInt64(y)
    var ww = UInt64(width)
    var hw = UInt64(height)
    if xw % block_w != 0 or yw % block_h != 0 or ww % block_w != 0 or hw % block_h != 0:
        return None
    if xw + ww > UInt64(tex_width) or yw + hw > UInt64(tex_height):
        return None
    var blocks_w = ww // block_w
    var blocks_h = hw // block_h
    var row = _checked_u32(blocks_w * block_bytes)
    if not row:
        return None
    var row_bytes = row.value()
    var byte_len = Int(row_bytes) * Int(blocks_h)
    var padded_u64 = (UInt64(row_bytes) + ROW_ALIGN - 1) // ROW_ALIGN * ROW_ALIGN
    var padded = _checked_u32(padded_u64)
    if not padded:
        return None
    var padded_bytes_per_row = padded.value()
    var staged_size = padded_u64 * blocks_h
    return Optional[TextureWriteLayout](
        TextureWriteLayout(
            row_bytes,
            padded_bytes_per_row,
            UInt32(blocks_h),
            byte_len,
            staged_size,
        )
    )


def checked_copy_texture_rows_geometry(
    src_format: TextureFormat,
    dst_format: TextureFormat,
    src_width: UInt32,
    src_height: UInt32,
    dst_width: UInt32,
    dst_height: UInt32,
    src_y: UInt32,
    dst_y: UInt32,
    width: UInt32,
    height: UInt32,
) -> Bool:
    """Format compatibility, block alignment, and mip-0 bounds for copying a non-empty `width x
    height` row band from `(0, src_y)` in `src` to `(0, dst_y)` in `dst`."""
    if width == 0 or height == 0:
        return False
    if src_format.remove_srgb_suffix() != dst_format.remove_srgb_suffix():
        return False
    var sd = src_format.block_dimensions()
    var dd = dst_format.block_dimensions()
    var bw = UInt64(sd[0])
    var bh = UInt64(sd[1])
    if bw == 0 or bh == 0 or UInt64(dd[0]) != bw or UInt64(dd[1]) != bh:
        return False
    var sy = UInt64(src_y)
    var dy = UInt64(dst_y)
    var ww = UInt64(width)
    var hh = UInt64(height)
    if sy % bh != 0 or dy % bh != 0 or ww % bw != 0 or hh % bh != 0:
        return False
    return (
        ww <= UInt64(src_width)
        and ww <= UInt64(dst_width)
        and sy + hh <= UInt64(src_height)
        and dy + hh <= UInt64(dst_height)
    )
