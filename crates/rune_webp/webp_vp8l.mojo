# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8l/mod.rs and stream.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""VP8L (lossless) decoder. Pixels are `UInt32` packed `r | g << 8 | b << 16 | a << 24`.

Deviations: the `PixelSink` trait/Vec-vs-slice duplication is one preallocated `List[UInt32]`; the 16-byte-tail
guard and the fast/slow split are kept (same error behaviour); sizes charged to the byte budget use Rust's
`size_of` values (4 bytes per pixel, 88 per Huffman group). The RGB8 and `*_into` entry points live in `webp.mojo`.
"""

from rune_webp.webp_error import ByteBudget, DecodeLimits
from rune_webp.webp_vp8l_bit import BitReader
from rune_webp.webp_vp8l_huffman import HUFFMAN_GROUP_SIZE, HuffmanGroup, HuffmanTree, resolve_entry
from rune_webp.webp_vp8l_transform import (
    TRANSFORM_COLOR_INDEXING,
    TRANSFORM_CROSS_COLOR,
    TRANSFORM_PREDICTOR,
    TRANSFORM_SUBTRACT_GREEN,
    Transform,
    add_pixels,
    subsample_size,
)

comptime VP8L_SIGNATURE: UInt8 = 0x2F
comptime NUM_LITERAL_CODES: Int = 256
comptime NUM_LENGTH_CODES: Int = 24
comptime MAX_COLOR_CACHE_BITS: Int = 11
comptime MIN_HUFFMAN_GROUP_BITS: Int = 20
comptime COLOR_CACHE_HASH_MUL: UInt32 = 0x1E35A7BD
comptime FAST_TAIL_BYTES: Int = 16


def distance_map() raises -> List[Int]:
    """DISTANCE_MAP as flat (dx, dy) pairs."""
    var text = (
        "0 1 1 0 1 1 -1 1 0 2 2 0 1 2 -1 2 2 1 -2 1 2 2 -2 2 0 3 3 0 1 3 -1 3 "
        "3 1 -3 1 2 3 -2 3 3 2 -3 2 0 4 4 0 1 4 -1 4 4 1 -4 1 3 3 -3 3 2 4 -2 4 "
        "4 2 -4 2 0 5 3 4 -3 4 4 3 -4 3 5 0 1 5 -1 5 5 1 -5 1 2 5 -2 5 5 2 -5 2 "
        "4 4 -4 4 3 5 -3 5 5 3 -5 3 0 6 6 0 1 6 -1 6 6 1 -6 1 2 6 -2 6 6 2 -6 2 "
        "4 5 -4 5 5 4 -5 4 3 6 -3 6 6 3 -6 3 0 7 7 0 1 7 -1 7 5 5 -5 5 7 1 -7 1 "
        "4 6 -4 6 6 4 -6 4 2 7 -2 7 7 2 -7 2 3 7 -3 7 7 3 -7 3 5 6 -5 6 6 5 -6 5 "
        "8 0 4 7 -4 7 7 4 -7 4 8 1 8 2 6 6 -6 6 8 3 5 7 -5 7 7 5 -7 5 8 4 6 7 "
        "-6 7 7 6 -7 6 8 5 7 7 -7 7 8 6 8 7 "
    )
    var out = List[Int]()
    for w in text.split(" "):
        if w.byte_length() > 0:
            out.append(atol(String(w)))
    return out^


@fieldwise_init
struct Vp8lHeader(Copyable, ImplicitlyCopyable):
    var width: Int
    var height: Int
    var has_alpha: Bool


def parse_header(data: List[UInt8], limits: DecodeLimits) raises -> Vp8lHeader:
    if len(data) < 5:
        raise Error("UnexpectedEof")
    if data[0] != VP8L_SIGNATURE:
        raise Error("InvalidHeader")
    var bits = Int(data[1]) | (Int(data[2]) << 8) | (Int(data[3]) << 16) | (Int(data[4]) << 24)
    var width = (bits & 0x3FFF) + 1
    var height = ((bits >> 14) & 0x3FFF) + 1
    var has_alpha = ((bits >> 28) & 1) != 0
    var version = (bits >> 29) & 0x07
    if version != 0:
        raise Error("UnsupportedFormat")
    _ = limits.check_dimensions(width, height)
    return Vp8lHeader(width, height, has_alpha)


struct StreamHeader(Copyable):
    var cache_bits: Int
    var cache_size: Int
    var huffman_bits: Int
    var meta_w: Int
    var meta_img: List[UInt32]
    var groups: List[HuffmanGroup]

    def __init__(out self):
        self.cache_bits = 0
        self.cache_size = 0
        self.huffman_bits = 0
        self.meta_w = 0
        self.meta_img = List[UInt32]()
        self.groups = List[HuffmanGroup]()


@always_inline
def meta_group(px: UInt32) -> Int:
    return Int(px & 0xFF) << 8 | Int((px >> 8) & 0xFF)


@always_inline
def hash_rgba(px: UInt32, cache_bits: Int) -> Int:
    var r = px & 0xFF
    var g = (px >> 8) & 0xFF
    var b = (px >> 16) & 0xFF
    var a = px >> 24
    var argb = (a << 24) | (r << 16) | (g << 8) | b
    return Int((argb * COLOR_CACHE_HASH_MUL) >> UInt32(32 - cache_bits))


def plane_code_to_distance(dmap: List[Int], width: Int, plane_code: Int) -> Int:
    if plane_code > 120:
        return plane_code - 120
    var dx = dmap[(plane_code - 1) * 2]
    var dy = dmap[(plane_code - 1) * 2 + 1]
    var dist = dy * width + dx
    if dist < 1:
        return 1
    return dist


def read_copy_value(prefix_code: Int, mut br: BitReader) raises -> Int:
    if prefix_code < 4:
        return prefix_code + 1
    var extra_bits = (prefix_code - 2) >> 1
    var offset = (2 + (prefix_code & 1)) << extra_bits
    return offset + br.read_bits(extra_bits) + 1


@always_inline
def read_copy_value_fast(prefix_code: Int, mut buf: UInt64, mut bits: Int) -> Int:
    if prefix_code < 4:
        return prefix_code + 1
    var extra_bits = (prefix_code - 2) >> 1
    var offset = (2 + (prefix_code & 1)) << extra_bits
    var extra = Int(buf & ((UInt64(1) << UInt64(extra_bits)) - 1))
    buf >>= UInt64(extra_bits)
    bits -= extra_bits
    return offset + extra + 1


@always_inline
def refill_if_needed(data: List[UInt8], mut byte_pos: Int, mut buf: UInt64, mut bits: Int):
    if bits < 56:
        var p = byte_pos
        var word: UInt64 = 0
        for i in range(8):
            word |= UInt64(data[p + i]) << UInt64(8 * i)
        buf |= word << UInt64(bits)
        byte_pos = p + ((63 - bits) >> 3)
        bits |= 56


@always_inline
def decode_fast(entries: List[UInt32], tree: HuffmanTree, mut buf: UInt64, mut bits: Int) -> Int:
    var peek = buf
    var entry = resolve_entry(entries, tree, peek)
    var ln = Int(entry >> 16)
    buf = peek >> UInt64(ln)
    bits -= ln
    return Int(entry & 0xFFFF)


def write_backref(
    dmap: List[Int],
    width: Int,
    num_pixels: Int,
    pos: Int,
    length: Int,
    plane_code: Int,
    mut out: List[UInt32],
    mut cache: List[UInt32],
    cache_bits: Int,
) raises:
    var dist = plane_code_to_distance(dmap, width, plane_code)
    if dist == 0 or dist > pos or length > num_pixels - pos:
        raise Error("InvalidBitstream")
    var src = pos - dist
    for i in range(length):
        out[pos + i] = out[src + i]
    if cache_bits > 0 and length > 0:
        # copy_cached: which pixels get inserted depends on the overlap case
        if dist == 1:
            var px = out[pos]
            cache[hash_rgba(px, cache_bits)] = px
            return
        var start = pos
        if dist < length:
            start = pos + (length - dist)
        for i in range(start, pos + length):
            var px = out[i]
            cache[hash_rgba(px, cache_bits)] = px


def decode_span_fast(
    dmap: List[Int],
    data: List[UInt8],
    limit: Int,
    mut byte_pos: Int,
    mut buf: UInt64,
    mut bits: Int,
    width: Int,
    num_pixels: Int,
    span_end: Int,
    mut pos: Int,
    g: HuffmanGroup,
    mut out: List[UInt32],
    mut cache: List[UInt32],
    cache_bits: Int,
) raises:
    var needs_alpha_refill = g.literal_max_bits > 56
    var p = pos
    while p < span_end and byte_pos <= limit:
        refill_if_needed(data, byte_pos, buf, bits)
        var code = decode_fast(g.entries, g.green, buf, bits)
        if code < NUM_LITERAL_CODES:
            var r = decode_fast(g.entries, g.red, buf, bits) & 0xFF
            var b = decode_fast(g.entries, g.blue, buf, bits) & 0xFF
            if needs_alpha_refill and bits < 15:
                refill_if_needed(data, byte_pos, buf, bits)
            var a = decode_fast(g.entries, g.alpha, buf, bits) & 0xFF
            var px = UInt32(r) | (UInt32(code) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)
            out[p] = px
            if cache_bits > 0:
                cache[hash_rgba(px, cache_bits)] = px
            p += 1
        elif code < NUM_LITERAL_CODES + NUM_LENGTH_CODES:
            var length = read_copy_value_fast(code - NUM_LITERAL_CODES, buf, bits)
            var dist_sym = decode_fast(g.entries, g.dist, buf, bits)
            if bits < 18:
                refill_if_needed(data, byte_pos, buf, bits)
            var plane_code = read_copy_value_fast(dist_sym, buf, bits)
            pos = p
            write_backref(dmap, width, num_pixels, p, length, plane_code, out, cache, cache_bits)
            p += length
        else:
            var key = code - NUM_LITERAL_CODES - NUM_LENGTH_CODES
            if key >= len(cache):
                pos = p
                raise Error("InvalidBitstream")
            out[p] = cache[key]
            p += 1
    pos = p


def decode_token_slow(
    dmap: List[Int],
    mut br: BitReader,
    g: HuffmanGroup,
    width: Int,
    num_pixels: Int,
    pos: Int,
    mut out: List[UInt32],
    mut cache: List[UInt32],
    cache_bits: Int,
) raises -> Int:
    var code = g.decode(g.green, br)
    if code < NUM_LITERAL_CODES:
        var r = g.decode(g.red, br) & 0xFF
        var b = g.decode(g.blue, br) & 0xFF
        var a = g.decode(g.alpha, br) & 0xFF
        var px = UInt32(r) | (UInt32(code) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)
        out[pos] = px
        if cache_bits > 0:
            cache[hash_rgba(px, cache_bits)] = px
        return 1
    elif code < NUM_LITERAL_CODES + NUM_LENGTH_CODES:
        var length = read_copy_value(code - NUM_LITERAL_CODES, br)
        var dist_sym = g.decode(g.dist, br)
        var plane_code = read_copy_value(dist_sym, br)
        write_backref(dmap, width, num_pixels, pos, length, plane_code, out, cache, cache_bits)
        return length
    else:
        var key = code - NUM_LITERAL_CODES - NUM_LENGTH_CODES
        if key >= len(cache):
            raise Error("InvalidBitstream")
        out[pos] = cache[key]
        return 1


def advance_xy(mut x: Int, mut y: Int, width: Int, delta: Int):
    var nx = x + delta
    if nx < width:
        x = nx
        return
    if nx == width:
        x = 0
        y += 1
    else:
        x = nx % width
        y = y + nx // width


def mask_and_sync(mut br: BitReader, byte_pos: Int, buf: UInt64, bits: Int):
    var masked = buf
    if bits < 64:
        masked = buf & ((UInt64(1) << UInt64(bits)) - 1)
    br.pos = byte_pos
    br.buf = masked
    br.bits = bits


def decode_single_group(
    dmap: List[Int],
    mut br: BitReader,
    width: Int,
    num_pixels: Int,
    g: HuffmanGroup,
    mut out: List[UInt32],
    mut cache: List[UInt32],
    cache_bits: Int,
) raises:
    var pos = 0
    var n = len(br.data)
    if n >= FAST_TAIL_BYTES:
        var limit = n - FAST_TAIL_BYTES
        var byte_pos = br.pos
        var buf = br.buf
        var bits = br.bits
        try:
            decode_span_fast(
                dmap, br.data, limit, byte_pos, buf, bits, width, num_pixels, num_pixels, pos, g, out, cache, cache_bits
            )
        except e:
            mask_and_sync(br, byte_pos, buf, bits)
            raise e^
        mask_and_sync(br, byte_pos, buf, bits)
    while pos < num_pixels:
        pos += decode_token_slow(dmap, br, g, width, num_pixels, pos, out, cache, cache_bits)


def decode_multi_group(
    dmap: List[Int],
    mut br: BitReader,
    width: Int,
    num_pixels: Int,
    huffman_bits: Int,
    meta_w: Int,
    meta_img: List[UInt32],
    groups: List[HuffmanGroup],
    mut out: List[UInt32],
    mut cache: List[UInt32],
    cache_bits: Int,
) raises:
    var tile_w = 1 << huffman_bits
    var tile_mask = tile_w - 1
    var pos = 0
    var x = 0
    var y = 0

    var n = len(br.data)
    if n >= FAST_TAIL_BYTES:
        var limit = n - FAST_TAIL_BYTES
        var byte_pos = br.pos
        var buf = br.buf
        var bits = br.bits
        while pos < num_pixels and byte_pos <= limit:
            var group_idx = meta_group(meta_img[(y >> huffman_bits) * meta_w + (x >> huffman_bits)])
            if group_idx >= len(groups):
                mask_and_sync(br, byte_pos, buf, bits)
                raise Error("InvalidBitstream")
            var tile_rem = tile_w - (x & tile_mask)
            if width - x < tile_rem:
                tile_rem = width - x
            var span_start = pos
            var lim = num_pixels - span_start
            var span_end = span_start + (tile_rem if tile_rem < lim else lim)
            try:
                decode_span_fast(
                    dmap, br.data, limit, byte_pos, buf, bits, width, num_pixels, span_end, pos, groups[group_idx], out, cache, cache_bits
                )
            except e:
                mask_and_sync(br, byte_pos, buf, bits)
                raise e^
            advance_xy(x, y, width, pos - span_start)
        mask_and_sync(br, byte_pos, buf, bits)

    if pos < num_pixels:
        var group_idx = meta_group(meta_img[(y >> huffman_bits) * meta_w + (x >> huffman_bits)])
        while pos < num_pixels:
            if (x & tile_mask) == 0:
                group_idx = meta_group(meta_img[(y >> huffman_bits) * meta_w + (x >> huffman_bits)])
            if group_idx >= len(groups):
                raise Error("InvalidBitstream")
            var step = decode_token_slow(
                dmap, br, groups[group_idx], width, num_pixels, pos, out, cache, cache_bits
            )
            pos += step
            if step == 1:
                x += 1
                if x == width:
                    x = 0
                    y += 1
            else:
                advance_xy(x, y, width, step)
                if pos < num_pixels:
                    group_idx = meta_group(
                        meta_img[(y >> huffman_bits) * meta_w + (x >> huffman_bits)]
                    )


def decode_image_stream(
    mut br: BitReader,
    width: Int,
    num_pixels: Int,
    header: StreamHeader,
    mut out: List[UInt32],
    limits: DecodeLimits,
) raises:
    var cache = List[UInt32](length=header.cache_size, fill=0)
    var dmap = distance_map()
    if header.huffman_bits == 0:
        if len(header.groups) == 0:
            raise Error("InvalidBitstream")
        decode_single_group(
            dmap, br, width, num_pixels, header.groups[0], out, cache, header.cache_bits
        )
        return
    decode_multi_group(
        dmap,
        br,
        width,
        num_pixels,
        header.huffman_bits,
        header.meta_w,
        header.meta_img,
        header.groups,
        out,
        cache,
        header.cache_bits,
    )


def decode_subimage_alloc(
    mut br: BitReader, width: Int, height: Int, limits: DecodeLimits, mut budget: ByteBudget
) raises -> List[UInt32]:
    var count = width * height
    budget.charge(count * 4)
    var header = read_stream_header(br, width, height, False, limits, budget)
    var pixels = List[UInt32](length=count, fill=0)
    decode_image_stream(br, width, count, header, pixels, limits)
    return pixels^


def read_stream_header(
    mut br: BitReader,
    width: Int,
    height: Int,
    read_meta: Bool,
    limits: DecodeLimits,
    mut budget: ByteBudget,
) raises -> StreamHeader:
    var h = StreamHeader()
    var cache_bits = 0
    if br.read_bit():
        var cb = br.read_bits(4)
        if cb == 0 or cb > MAX_COLOR_CACHE_BITS:
            raise Error("InvalidBitstream")
        cache_bits = cb
    var cache_size = 0
    if cache_bits > 0:
        cache_size = 1 << cache_bits
    budget.charge(cache_size * 4)

    var huffman_bits = 0
    var meta_w = 0
    var num_groups = 1
    if read_meta and br.read_bit():
        var hb = br.read_bits(3) + 2
        var mw = subsample_size(width, hb)
        var mh = subsample_size(height, hb)
        _ = limits.check_image_bytes(mw, mh, 4)
        var meta = decode_subimage_alloc(br, mw, mh, limits, budget)
        var max_code = 0
        for i in range(len(meta)):
            var code = meta_group(meta[i])
            if code > max_code:
                max_code = code
        huffman_bits = hb
        meta_w = mw
        num_groups = max_code + 1
        h.meta_img = meta^

    budget.charge(num_groups * HUFFMAN_GROUP_SIZE)
    if num_groups * MIN_HUFFMAN_GROUP_BITS > br.remaining_bits():
        raise Error("UnexpectedEof")
    var green_size = NUM_LITERAL_CODES + NUM_LENGTH_CODES + cache_size
    for _ in range(num_groups):
        h.groups.append(HuffmanGroup.read(br, green_size, budget))
    h.cache_bits = cache_bits
    h.cache_size = cache_size
    h.huffman_bits = huffman_bits
    h.meta_w = meta_w
    return h^


struct ParsedPayloadStream(Copyable):
    var br: BitReader
    var transforms: List[Transform]
    var cur_width: Int
    var header: StreamHeader
    var out_bytes: Int

    def __init__(out self, var br: BitReader):
        self.br = br^
        self.transforms = List[Transform]()
        self.cur_width = 0
        self.header = StreamHeader()
        self.out_bytes = 0


def read_transforms(
    mut br: BitReader,
    width: Int,
    height: Int,
    limits: DecodeLimits,
    mut budget: ByteBudget,
    mut transforms: List[Transform],
) raises -> Int:
    var seen_mask = 0
    var cur_width = width
    while br.read_bit():
        var kind = br.read_bits(2)
        var bit = 1 << kind
        if (seen_mask & bit) != 0 or len(transforms) >= 4:
            raise Error("InvalidBitstream")
        seen_mask |= bit
        if kind == 0 or kind == 1:
            var size_bits = br.read_bits(3) + 2
            var bw = subsample_size(cur_width, size_bits)
            var bh = subsample_size(height, size_bits)
            _ = limits.check_image_bytes(bw, bh, 4)
            var data = decode_subimage_alloc(br, bw, bh, limits, budget)
            var t = Transform(TRANSFORM_PREDICTOR if kind == 0 else TRANSFORM_CROSS_COLOR)
            t.width = cur_width
            t.size_bits = size_bits
            t.block_w = bw
            t.data = data^
            transforms.append(t^)
        elif kind == 2:
            var t = Transform(TRANSFORM_SUBTRACT_GREEN)
            t.width = cur_width
            transforms.append(t^)
        else:
            var table_size = br.read_bits(8) + 1
            var palette = decode_subimage_alloc(br, table_size, 1, limits, budget)
            for i in range(1, len(palette)):
                palette[i] = add_pixels(palette[i], palette[i - 1])
            var width_bits = 0
            if table_size <= 2:
                width_bits = 3
            elif table_size <= 4:
                width_bits = 2
            elif table_size <= 16:
                width_bits = 1
            var t = Transform(TRANSFORM_COLOR_INDEXING)
            t.unpacked_width = cur_width
            cur_width = subsample_size(cur_width, width_bits)
            t.packed_width = cur_width
            t.width_bits = width_bits
            t.palette = palette^
            transforms.append(t^)
    return cur_width


def parse_payload_stream(
    payload: List[UInt8], width: Int, height: Int, limits: DecodeLimits
) raises -> ParsedPayloadStream:
    var out_bytes = limits.check_image_bytes(width, height, 4)
    var budget = ByteBudget.new(limits.max_bytes)
    budget.charge(out_bytes)
    var p = ParsedPayloadStream(BitReader(payload.copy()))
    p.cur_width = read_transforms(p.br, width, height, limits, budget, p.transforms)
    p.header = read_stream_header(p.br, p.cur_width, height, True, limits, budget)
    p.out_bytes = out_bytes
    return p^


def decode_payload_pixels(
    payload: List[UInt8], width: Int, height: Int, limits: DecodeLimits
) raises -> List[UInt32]:
    """Decode a VP8L image payload (after the 5-byte header) into packed pixels."""
    var parsed = parse_payload_stream(payload, width, height, limits)
    var total_pixels = parsed.out_bytes // 4
    var stream_pixels = parsed.cur_width * height
    var pixels = List[UInt32](length=total_pixels, fill=0)
    decode_image_stream(
        parsed.br, parsed.cur_width, stream_pixels, parsed.header, pixels, limits
    )
    for i in range(len(parsed.transforms) - 1, -1, -1):
        parsed.transforms[i].apply_inverse(pixels, height)
    return pixels^


def pixels_to_rgba8(pixels: List[UInt32]) -> List[UInt8]:
    var out = List[UInt8](length=len(pixels) * 4, fill=0)
    for i in range(len(pixels)):
        var px = pixels[i]
        out[i * 4] = UInt8(px & 0xFF)
        out[i * 4 + 1] = UInt8((px >> 8) & 0xFF)
        out[i * 4 + 2] = UInt8((px >> 16) & 0xFF)
        out[i * 4 + 3] = UInt8(px >> 24)
    return out^


def decode_rgba8_alloc(data: List[UInt8], limits: DecodeLimits) raises -> List[UInt8]:
    var hdr = parse_header(data, limits)
    var payload = List[UInt8](length=len(data) - 5, fill=0)
    for i in range(len(payload)):
        payload[i] = data[5 + i]
    return pixels_to_rgba8(decode_payload_pixels(payload, hdr.width, hdr.height, limits))
