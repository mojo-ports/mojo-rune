# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/ktx2/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""KTX2 header/DFD/KVD parsing, level-index parsing, mip level selection, Zstandard level decode
(supercompression scheme 2) and the in-memory decode to a block mip chain (step 73.16).

Deviations (Mojo 1.3 has no closures, threads or unwinding here):
- Rust `alive: &dyn Fn() -> bool` cancellation is dropped: `decode_bytes_with_limits` always runs.
- Rust `Option<Result<Decoded, ImageError>>` is `BlockMipChain` or a raised `Error`; `None` is gone.
- Rust `Arc<[u8]>` level buffers are `List[UInt8]`.
- Rust `u64` level offsets and lengths are read as `Int`; a value with the sign bit set is
  reported as `KTX2 level offset overflow` or `KTX2 level length overflow`.
- Not ported here: the file-backed readers (`read_file_or_ktx2*`, `FileOrKtx2`,
  `Ktx2PreBodyDecision`, `Ktx2FileHeader`), the test-only counters and `decode_blocks_to_rgba`.
  They need the image cache and file I/O, which wait for the thread layer (step 161).
- The DFD gamut is decoded but `BlockMipChain` carries no gamut field, so only `srgb` and
  `premultiplied` reach the chain.
"""

from rune_image.blocks import BlockFormat, BlockMipChain, Blocks, astc_format, bc7_format, level_byte_len, block_chain_from_blocks
from rune_image.header.ktx2_probe import HEADER_BYTES, parse_raw_header
from rune_image.lib import ColorGamut, MAX_ALLOC, MAX_SIDE
from rune_image.limits import ImageLimits, max_source_pixels, max_source_side
from rune_image.mips.dims import mip_dimensions
from rune_image.ktx2.zstd.mod import decompress_into


comptime LEVEL_INDEX_ENTRY_BYTES: Int = 24


@fieldwise_init
struct Ktx2Header(Copyable, Movable):
    """Rust `Ktx2Header`: the validated fields the decode path reads."""

    var format: BlockFormat
    var default_srgb: Bool
    var width: Int
    var height: Int
    var level_count: Int
    var supercompression: Int
    var dfd_offset: Int
    var dfd_length: Int
    var kvd_offset: Int
    var kvd_length: Int


@fieldwise_init
struct LevelEntry(Copyable, ImplicitlyCopyable):
    """Rust `LevelEntry`: one 24-byte level index record."""

    var byte_offset: Int
    var byte_length: Int
    var uncompressed_byte_length: Int


@fieldwise_init
struct DfdInfo(Copyable, ImplicitlyCopyable):
    """Rust `DfdInfo`: colour fields from the basic Data Format Descriptor."""

    var gamut: ColorGamut
    var srgb: Bool
    var premultiplied: Bool


def _u32_at(b: List[UInt8], at: Int) -> Int:
    """Rust `le_u32` for a range the caller has already bounds-checked."""
    return Int(b[at]) | (Int(b[at + 1]) << 8) | (Int(b[at + 2]) << 16) | (Int(b[at + 3]) << 24)


def _u64_at(b: List[UInt8], at: Int) -> Int:
    """Rust `le_u64`: the low 63 bits are kept; a set sign bit is reported as negative."""
    var lo = _u32_at(b, at)
    var hi = _u32_at(b, at + 4)
    return lo | (hi << 32)


def _slice(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(b[i])
    return out^


def _bytes_equal(b: List[UInt8], start: Int, end: Int, lit: String) -> Bool:
    var s = lit.as_bytes()
    if end - start != len(s):
        return False
    for i in range(len(s)):
        if b[start + i] != s[i]:
            return False
    return True


def _vk_format_to_block(vk_format: Int) raises -> Tuple[BlockFormat, Bool]:
    """Rust `vk_format_to_block`: VkFormat to (block format, default sRGB) for BC7 and ASTC LDR."""
    if vk_format == 145:
        return (bc7_format(), False)
    if vk_format == 146:
        return (bc7_format(), True)
    if vk_format >= 157 and vk_format <= 184:
        # Pairs (linear, sRGB) for each ASTC 2D footprint, in VkFormat order.
        var idx = (vk_format - 157) // 2
        var srgb = (vk_format - 157) % 2 == 1
        var footprints = [4, 4, 5, 4, 5, 5, 6, 5, 6, 6, 8, 5, 8, 6, 8, 8, 10, 5, 10, 6, 10, 8, 10, 10, 12, 10, 12, 12]
        return (astc_format(footprints[2 * idx], footprints[2 * idx + 1]), srgb)
    raise Error("ImageError(\"unsupported KTX2 vkFormat " + String(vk_format) + " (expected ASTC LDR or BC7)\")")


def parse_header(hdr: List[UInt8]) raises -> Ktx2Header:
    """Rust `parse_header`: an 80-byte header to the decode fields."""
    var raw = parse_raw_header(hdr)
    var fmt = _vk_format_to_block(raw.vk_format)
    return Ktx2Header(
        fmt[0],
        fmt[1],
        raw.width,
        raw.height,
        raw.level_count,
        raw.supercompression,
        raw.dfd_offset,
        raw.dfd_length,
        raw.kvd_offset,
        raw.kvd_length,
    )


def parse_level_index(bytes: List[UInt8], level_count: Int) raises -> List[LevelEntry]:
    """Rust `parse_level_index`: `bytes` starts at the level index, just after the header."""
    var need = level_count * LEVEL_INDEX_ENTRY_BYTES
    if len(bytes) < need:
        raise Error("ImageError(\"truncated KTX2 level index\")")
    var entries = List[LevelEntry]()
    for i in range(level_count):
        var base = i * LEVEL_INDEX_ENTRY_BYTES
        entries.append(
            LevelEntry(_u64_at(bytes, base), _u64_at(bytes, base + 8), _u64_at(bytes, base + 16))
        )
    return entries^


def parse_dfd(dfd: List[UInt8], default_srgb: Bool) raises -> DfdInfo:
    """Rust `parse_dfd`: the Khronos basic DFD block (`vendorId == 0`, `descriptorType == 0`)."""
    if len(dfd) < 28:
        raise Error("ImageError(\"missing or truncated KTX2 basic DFD\")")
    var total_size = _u32_at(dfd, 0)
    if total_size < 28 or total_size != len(dfd) or total_size % 4 != 0:
        raise Error("ImageError(\"invalid KTX2 DFD totalSize\")")
    var pos = 4
    var have_basic = False
    var basic = DfdInfo(ColorGamut.Srgb, False, False)
    while pos < total_size:
        if total_size - pos < 8:
            raise Error("ImageError(\"truncated KTX2 DFD descriptor block\")")
        var w0 = _u32_at(dfd, pos)
        var w1 = _u32_at(dfd, pos + 4)
        var vendor_id = w0 & 0x1FFFF
        var desc_type = (w0 >> 17) & 0x7FFF
        var block_size = (w1 >> 16) & 0xFFFF
        if block_size < 8 or block_size % 4 != 0 or pos + block_size > total_size:
            raise Error("ImageError(\"invalid KTX2 DFD descriptor block size\")")
        if vendor_id == 0 and desc_type == 0:
            if block_size < 24 or (block_size - 24) % 16 != 0:
                raise Error("ImageError(\"invalid KTX2 basic DFD block size\")")
            if not have_basic:
                var w2 = _u32_at(dfd, pos + 8)
                var primaries = (w2 >> 8) & 0xFF
                var transfer = (w2 >> 16) & 0xFF
                var flags = (w2 >> 24) & 0xFF
                var gamut = ColorGamut.Srgb
                if primaries == 4:
                    gamut = ColorGamut.Bt2020
                elif primaries == 10:
                    gamut = ColorGamut.DisplayP3
                var srgb = default_srgb
                if transfer == 1:
                    srgb = False
                elif transfer == 2:
                    srgb = True
                elif transfer != 0:
                    raise Error(
                        "ImageError(\"unsupported KTX2 DFD transferFunction " + String(transfer)
                        + " (expected linear or sRGB)\")"
                    )
                basic = DfdInfo(gamut, srgb, (flags & 1) != 0)
                have_basic = True
        pos += block_size
    if not have_basic:
        raise Error("ImageError(\"missing KTX2 basic DFD block\")")
    return basic


def validate_kvd(kvd: List[UInt8]) raises:
    """Rust `validate_kvd`: 4-byte aligned entries, zero padding, NUL-terminated keys, and only
    the top-left `KTXorientation` value `rd` (absent means `rd`)."""
    if len(kvd) % 4 != 0:
        raise Error("ImageError(\"KTX2 KVD length is not 4-byte aligned\")")
    var pos = 0
    while pos < len(kvd):
        if len(kvd) - pos < 4:
            raise Error("ImageError(\"truncated KTX2 key/value header\")")
        var kv_len = _u32_at(kvd, pos)
        pos += 4
        var padded = (kv_len + 3) // 4 * 4
        var entry_end = pos + kv_len
        var padded_end = pos + padded
        if padded_end > len(kvd):
            raise Error("ImageError(\"truncated KTX2 key/value entry or alignment padding\")")
        for i in range(entry_end, padded_end):
            if kvd[i] != 0:
                raise Error("ImageError(\"non-zero KTX2 KVD alignment padding\")")
        var nul = -1
        for i in range(pos, entry_end):
            if kvd[i] == 0:
                nul = i
                break
        if nul < 0:
            raise Error("ImageError(\"incomplete KTX2 key/value entry (missing NUL)\")")
        if nul == pos:
            raise Error("ImageError(\"empty KTX2 key/value key\")")
        if _bytes_equal(kvd, pos, nul, "KTXorientation"):
            var val_end = entry_end
            while val_end > nul + 1 and kvd[val_end - 1] == 0:
                val_end -= 1
            if not _bytes_equal(kvd, nul + 1, val_end, "rd"):
                var orient = String("")
                for i in range(nul + 1, val_end):
                    orient += chr(Int(kvd[i]))
                raise Error("ImageError(\"unsupported KTX2 KTXorientation '" + orient + "' (expected top-left 'rd')\")")
        pos = padded_end


def pick_start_level(w: Int, h: Int, level_count: Int, max_px: Int) -> Int:
    """Rust `pick_start_level`: all levels whose long side is at most `max_px`, plus the next larger
    level when no level's long side equals `max_px`."""
    var found = False
    var first_lv = 0
    var first_long = 0
    for lv in range(level_count):
        var d = mip_dimensions(w, h, lv)
        var long_side = max(d[0], d[1])
        if long_side <= max_px:
            found = True
            first_lv = lv
            first_long = long_side
            break
    if not found:
        return max(level_count - 1, 0)
    if first_lv == 0:
        return 0
    if first_long == max_px:
        return first_lv
    return first_lv - 1


def validate_limits(
    hdr: Ktx2Header, has_max_px: Bool, max_px: Int, limits: ImageLimits
) raises -> Tuple[Int, Int, Int, Int]:
    """Rust `validate_limits`: returns (first level, end level, first level width, height)."""
    var src_side = max_source_side(limits) if has_max_px else min(limits.max_side, MAX_SIDE)
    var src_pixels = max_source_pixels(limits) if has_max_px else limits.max_pixels
    if hdr.width > src_side or hdr.height > src_side or hdr.width * hdr.height > src_pixels:
        raise Error("ImageError(\"image exceeds pixel budget\")")
    var first_level = 0
    if has_max_px:
        first_level = pick_start_level(hdr.width, hdr.height, hdr.level_count, max_px)
    var end_level = hdr.level_count if limits.mips else min(first_level + 1, hdr.level_count)
    var out = mip_dimensions(hdr.width, hdr.height, first_level)
    var out_side = min(limits.max_side, MAX_SIDE)
    if out[0] > out_side or out[1] > out_side or out[0] * out[1] > limits.max_pixels:
        raise Error("ImageError(\"image exceeds pixel budget\")")
    return (first_level, end_level, out[0], out[1])


def decompress_level(hdr: Ktx2Header, entry: LevelEntry, raw: List[UInt8], mw: Int, mh: Int) raises -> List[UInt8]:
    """Rust `decompress_level`: checks the uncompressed length, then copies (scheme 0) or
    Zstandard-decodes (scheme 2) one level."""
    var expected = level_byte_len(hdr.format, mw, mh)
    if expected < 0:
        raise Error("ImageError(\"KTX2 level byte length overflow\")")
    if entry.uncompressed_byte_length != expected:
        raise Error(
            "ImageError(\"KTX2 level uncompressedByteLength " + String(entry.uncompressed_byte_length)
            + " does not match expected " + String(expected) + " for " + String(mw) + "x" + String(mh) + "\")"
        )
    if hdr.supercompression == 0:
        if len(raw) != expected:
            raise Error(
                "ImageError(\"KTX2 level byteLength " + String(len(raw)) + " does not match expected "
                + String(expected) + "\")"
            )
        return raw.copy()
    if hdr.supercompression == 2:
        var out = List[UInt8](length=expected, fill=0)
        var written = decompress_into(raw, out)
        if written != expected:
            raise Error(
                "ImageError(\"KTX2 zstd level decoded " + String(written) + " bytes, expected " + String(expected) + "\")"
            )
        return out^
    raise Error("ImageError(\"unsupported KTX2 supercompression scheme\")")


def decode_bytes_with_limits(
    bytes: List[UInt8], has_max_px: Bool, max_px: Int, limits: ImageLimits
) raises -> BlockMipChain:
    """Rust `decode_bytes_with_limits`: decodes a KTX2 file held in memory, reading only the levels
    needed for `max_px` (or all levels when `has_max_px` is False)."""
    if len(bytes) < HEADER_BYTES:
        raise Error("ImageError(\"truncated KTX2 header\")")
    var hdr = parse_header(_slice(bytes, 0, HEADER_BYTES))
    var limits_out = validate_limits(hdr, has_max_px, max_px, limits)
    var first_level = limits_out[0]
    var end_level = limits_out[1]
    var out_w = limits_out[2]
    var out_h = limits_out[3]
    var index_bytes = _slice(bytes, HEADER_BYTES, len(bytes))
    var entries = parse_level_index(index_bytes, hdr.level_count)

    var dfd_bytes = List[UInt8]()
    if hdr.dfd_length > 0:
        var start = hdr.dfd_offset
        var end = start + hdr.dfd_length
        if end > len(bytes):
            raise Error("ImageError(\"truncated KTX2 DFD\")")
        dfd_bytes = _slice(bytes, start, end)
    var dfd = parse_dfd(dfd_bytes, hdr.default_srgb)

    if hdr.kvd_length > 0:
        var start = hdr.kvd_offset
        var end = start + hdr.kvd_length
        if end > len(bytes):
            raise Error("ImageError(\"truncated KTX2 KVD\")")
        validate_kvd(_slice(bytes, start, end))

    var max_alloc = min(limits.max_alloc, MAX_ALLOC)
    var total_bytes = 0
    var levels = List[List[UInt8]]()
    for lv in range(first_level, end_level):
        var entry = entries[lv]
        var d = mip_dimensions(hdr.width, hdr.height, lv)
        var expected = level_byte_len(hdr.format, d[0], d[1])
        if expected < 0:
            raise Error("ImageError(\"KTX2 level byte length overflow\")")
        total_bytes += expected
        if total_bytes > max_alloc:
            raise Error("ImageError(\"image exceeds pixel budget\")")
        if entry.byte_offset < 0:
            raise Error("ImageError(\"KTX2 level offset overflow\")")
        if entry.byte_length < 0:
            raise Error("ImageError(\"KTX2 level length overflow\")")
        var start = entry.byte_offset
        var end = start + entry.byte_length
        if end > len(bytes):
            raise Error("ImageError(\"truncated KTX2 level " + String(lv) + " data\")")
        var raw = _slice(bytes, start, end)
        levels.append(decompress_level(hdr, entry, raw, d[0], d[1]))

    var blocks = Blocks(hdr.format, out_w, out_h, levels^, dfd.gamut, dfd.srgb, dfd.premultiplied)
    return block_chain_from_blocks(blocks^, limits)
