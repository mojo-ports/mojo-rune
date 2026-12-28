# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/blocks.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Block-compressed formats (`BlockFormat`, `Blocks`) and the retained block mip chain for ASTC LDR
and BC7 images supplied in memory or loaded from KTX2.

Deviation (step 71 scope): the software ASTC and BC7 block decoders live in `ktx2/` (step 73), so
`BlockMipChain.decode_level_raw_rgba` and `decode_level_straight_rgba` raise NotPorted. The
validation, level geometry, level picking and byte accounting are ported here. Procwatch leases
and the GPU-only metadata (`BlockGpuOnlyMeta`, `BlockPageMeta`) belong to steps 72 and 79.
"""

from rune_image.lib import ColorGamut, ImageError, MAX_ALLOC, MAX_SIDE, not_ported
from rune_image.limits import ImageLimits
from rune_image.mips.dims import mip_count_for, mip_dimensions, select_mip_level_for_size, pick_mip_level_for_size
from rune_image.place import ImageFilter


enum BlockKind(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `BlockFormat` variants: `Astc { w, h }` (2D LDR footprint) or `Bc7` (4x4)."""

    case Astc
    case Bc7


@fieldwise_init
struct BlockFormat(Copyable, ImplicitlyCopyable, Equatable):
    """`w` and `h` are used only for `Astc`; `Bc7` is always 4x4."""

    var kind: BlockKind
    var w: Int
    var h: Int

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.w == other.w and self.h == other.h

    def debug_string(self) -> String:
        """Rust `{:?}` for `BlockFormat`."""
        if self.kind == BlockKind.Bc7:
            return "Bc7"
        return "Astc { w: " + String(self.w) + ", h: " + String(self.h) + " }"


def astc_format(w: Int, h: Int) -> BlockFormat:
    return BlockFormat(BlockKind.Astc, w, h)


def bc7_format() -> BlockFormat:
    return BlockFormat(BlockKind.Bc7, 4, 4)


def block_dimensions(f: BlockFormat) -> Tuple[Int, Int]:
    if f.kind == BlockKind.Bc7:
        return (4, 4)
    return (f.w, f.h)


def block_bytes(f: BlockFormat) -> Int:
    """16 bytes per compressed block for every ASTC 2D LDR size and BC7."""
    return 16


def block_format_is_valid(f: BlockFormat) -> Bool:
    """Whether `f` is BC7 or one of the 14 ASTC 2D LDR footprints."""
    if f.kind == BlockKind.Bc7:
        return True
    var w = f.w
    var h = f.h
    return (
        (w == 4 and h == 4)
        or (w == 5 and h == 4)
        or (w == 5 and h == 5)
        or (w == 6 and h == 5)
        or (w == 6 and h == 6)
        or (w == 8 and h == 5)
        or (w == 8 and h == 6)
        or (w == 8 and h == 8)
        or (w == 10 and h == 5)
        or (w == 10 and h == 6)
        or (w == 10 and h == 8)
        or (w == 10 and h == 10)
        or (w == 12 and h == 10)
        or (w == 12 and h == 12)
    )


def level_byte_len(f: BlockFormat, width: Int, height: Int) -> Int:
    """Exact byte length of one tightly packed row-major level, or -1 where Rust returns `None`."""
    if not block_format_is_valid(f) or width == 0 or height == 0:
        return -1
    var d = block_dimensions(f)
    var bx = (width + d[0] - 1) // d[0]
    var by = (height + d[1] - 1) // d[1]
    return bx * by * block_bytes(f)


@fieldwise_init
struct Blocks(Copyable, Movable):
    """Rust `Blocks`: block-compressed mip chain supplied directly in memory."""

    var format: BlockFormat
    var size_w: Int
    var size_h: Int
    var levels: List[List[UInt8]]
    var gamut: ColorGamut
    var srgb: Bool
    var premultiplied: Bool


def checked_rgba_bytes(width: Int, height: Int, max_alloc: Int) raises -> Int:
    """`width * height * 4` when non-zero and within `max_alloc` (clamped to `MAX_ALLOC`)."""
    var cap = max_alloc if max_alloc < MAX_ALLOC else MAX_ALLOC
    if width == 0 or height == 0:
        raise Error("ImageError(\"block image has zero dimension\")")
    var bytes = width * height * 4
    if bytes > cap:
        raise Error("ImageError(\"image exceeds pixel budget\")")
    return bytes


struct BlockMipChain(Copyable, Movable):
    """Retained CPU block-compressed mip chain held inside `Decoded` without expanding to RGBA."""

    var format: BlockFormat
    var size_w: Int
    var size_h: Int
    var levels: List[List[UInt8]]
    var srgb: Bool
    var premultiplied: Bool
    var total_bytes: Int
    var max_alloc: Int

    def __init__(out self):
        self.format = bc7_format()
        self.size_w = 0
        self.size_h = 0
        self.levels = List[List[UInt8]]()
        self.srgb = False
        self.premultiplied = False
        self.total_bytes = 0
        self.max_alloc = 0

    def mip_count(self) -> Int:
        return len(self.levels)

    def level_dimensions(self, level: Int) -> Optional[Tuple[Int, Int]]:
        if level >= len(self.levels):
            return None
        return mip_dimensions(self.size_w, self.size_h, level)

    def level_bytes(self, level: Int) -> Optional[Int]:
        """Byte count of `level` (the bytes themselves stay in `levels`), or None when out of range."""
        if level >= len(self.levels):
            return None
        return len(self.levels[level])

    def select_level(self, drawn_w: Float32, drawn_h: Float32) -> Optional[Int]:
        if len(self.levels) == 0:
            return None
        var lv = select_mip_level_for_size(self.size_w, self.size_h, drawn_w, drawn_h)
        if not lv:
            return None
        var v = lv.value()
        return Optional[Int](min(v, len(self.levels) - 1))

    def pick_level(self, drawn_w: Float32, drawn_h: Float32, filter: ImageFilter, limit: Int) -> Tuple[Int, Int, Int]:
        return pick_block_level(self.size_w, self.size_h, len(self.levels), drawn_w, drawn_h, filter, limit)

    def decode_level_raw_rgba(self, level: Int) raises -> Tuple[Int, Int, List[UInt8]]:
        """Software ASTC/BC7 decode to RGBA8 (step 73: the `ktx2` block decoders are not ported)."""
        raise not_ported("block software decode (ASTC/BC7 decoders are step 73)")

    def decode_level_straight_rgba(self, level: Int, gamut: ColorGamut, convert_to_srgb: Bool) raises -> Tuple[Int, Int, List[UInt8]]:
        """Straight-alpha readback; depends on `decode_level_raw_rgba` (step 73)."""
        raise not_ported("block straight RGBA readback (depends on the step 73 block decoders)")


def block_chain_from_blocks(var blocks: Blocks, limits: ImageLimits) raises -> BlockMipChain:
    """Rust `BlockMipChain::from_blocks` validation. `decoded.mojo` wraps the result into a `Decoded`."""
    if not block_format_is_valid(blocks.format):
        raise Error("ImageError(\"unsupported block format: " + blocks.format.debug_string() + "\")")
    var w = blocks.size_w
    var h = blocks.size_h
    if w == 0 or h == 0:
        raise Error("ImageError(\"block image has zero dimension\")")
    var max_side = limits.max_side if limits.max_side < MAX_SIDE else MAX_SIDE
    if w > max_side or h > max_side:
        raise Error("ImageError(\"block image dimensions " + String(w) + "x" + String(h) + " exceed maximum side of " + String(max_side) + " px\")")
    if w * h > limits.max_pixels:
        raise Error("ImageError(\"image exceeds pixel budget\")")
    if len(blocks.levels) == 0:
        raise Error("ImageError(\"block image must contain at least one mip level\")")
    var max_mips = mip_count_for(w, h)
    if len(blocks.levels) > max_mips:
        raise Error("ImageError(\"block image has " + String(len(blocks.levels)) + " mip levels, exceeding maximum " + String(max_mips) + " for " + String(w) + "x" + String(h) + "\")")
    var total_bytes = 0
    var max_alloc = limits.max_alloc if limits.max_alloc < MAX_ALLOC else MAX_ALLOC
    for level in range(len(blocks.levels)):
        var d = mip_dimensions(w, h, level)
        var expected = level_byte_len(blocks.format, d[0], d[1])
        if expected < 0:
            raise Error("ImageError(\"block mip byte length overflow\")")
        var got = len(blocks.levels[level])
        if got != expected:
            raise Error("ImageError(\"block mip level " + String(level) + " (" + String(d[0]) + "x" + String(d[1]) + ") has " + String(got) + " bytes, expected " + String(expected) + "\")")
        total_bytes += expected
        if total_bytes > max_alloc:
            raise Error("ImageError(\"image exceeds pixel budget\")")
    var chain = BlockMipChain()
    chain.format = blocks.format
    chain.size_w = w
    chain.size_h = h
    chain.srgb = blocks.srgb
    chain.premultiplied = blocks.premultiplied
    chain.total_bytes = total_bytes
    chain.max_alloc = max_alloc
    chain.levels = blocks.levels.copy()
    return chain^


def pick_block_level(size_w: Int, size_h: Int, mip_count: Int, drawn_w: Float32, drawn_h: Float32, filter: ImageFilter, limit: Int) -> Tuple[Int, Int, Int]:
    """Rust `pick_block_level`: `pick_mip_level_for_size` clamped to `0..mip_count`."""
    var max_lv = mip_count - 1 if mip_count > 0 else 0
    var p = pick_mip_level_for_size(size_w, size_h, drawn_w, drawn_h, filter, limit)
    if p[0] <= max_lv:
        return p
    var d = mip_dimensions(size_w, size_h, max_lv)
    return (max_lv, d[0], d[1])
