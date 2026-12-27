# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/glyf.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""WOFF2 transformed `glyf`/`loca` and `hmtx` table reconstruction (W3C WOFF2 5.1-5.4).

Slices of a buffer are passed as (buffer, offset, length). Signed 16-bit quantities are plain `Int`
(sign-extended). `ByteBatch` of the Rust code (a 256-byte write combiner) is kept as a struct so the
upstream batching tests port unchanged.
"""

from rune_brotli.brotli_mem import memcpy_bytes
from rune_text_fonts.woff2_cursor import (
    Cursor,
    invalid_transform,
    size_limit,
)

# Maximum points allowed in a single reconstructed simple glyph (endPtsOfContours is u16).
comptime MAX_GLYPH_POINTS: Int = 65_535
# Maximum component records allowed in a single composite glyph.
comptime MAX_COMPOSITE_COMPONENTS: Int = 4_096

# TrueType simple glyph point flags.
comptime TT_ON_CURVE: Int = 0x01
comptime TT_X_SHORT: Int = 0x02
comptime TT_Y_SHORT: Int = 0x04
comptime TT_REPEAT: Int = 0x08
comptime TT_X_SAME_OR_POS: Int = 0x10
comptime TT_Y_SAME_OR_POS: Int = 0x20
comptime TT_OVERLAP_SIMPLE: Int = 0x40

# TrueType composite glyph component flags.
comptime COMP_ARG_1_AND_2_ARE_WORDS: Int = 0x0001
comptime COMP_WE_HAVE_A_SCALE: Int = 0x0008
comptime COMP_MORE_COMPONENTS: Int = 0x0020
comptime COMP_WE_HAVE_AN_X_AND_Y_SCALE: Int = 0x0040
comptime COMP_WE_HAVE_A_TWO_BY_TWO: Int = 0x0080
comptime COMP_WE_HAVE_INSTRUCTIONS: Int = 0x0100


struct ReconstructedGlyf(Movable):
    """Output of reconstructing a WOFF2-transformed `glyf` + `loca` pair."""

    var glyf: List[UInt8]
    var loca: List[UInt8]
    var index_format: Int
    var x_mins: List[Int]

    def __init__(out self):
        self.glyf = List[UInt8]()
        self.loca = List[UInt8]()
        self.index_format = 0
        self.x_mins = List[Int]()

    def take_glyf(mut self) -> List[UInt8]:
        var t = List[UInt8]()
        swap(t, self.glyf)
        return t^

    def take_loca(mut self) -> List[UInt8]:
        var t = List[UInt8]()
        swap(t, self.loca)
        return t^

    def take_x_mins(mut self) -> List[Int]:
        var t = List[Int]()
        swap(t, self.x_mins)
        return t^


@always_inline
def push_u16(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


@always_inline
def push_u32(mut out: List[UInt8], v: Int):
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))


def append_bytes(mut out: List[UInt8], src: List[UInt8]):
    """Appends all of `src` to `out` (`extend_from_slice`)."""
    var n = len(src)
    if n == 0:
        return
    var base = len(out)
    out.resize(base + n, 0)
    memcpy_bytes(out.unsafe_ptr().unsafe_offset(base).unsafe_origin_cast[MutAnyOrigin](), src.unsafe_ptr(), n)


@always_inline
def pad_to(mut buf: List[UInt8], align: Int):
    var rem = len(buf) % align
    if rem != 0:
        for _ in range(align - rem):
            buf.append(0)


def reconstruct_glyf_and_loca(
    data: List[UInt8], d_off: Int, d_len: Int, expected_loca_len: Int, max_bytes: Int
) raises -> ReconstructedGlyf:
    """Reconstructs standard SFNT `glyf` and `loca` tables from a WOFF2-transformed `glyf` stream
    `data[d_off .. d_off + d_len]`."""
    var header = Cursor(data, d_off, d_off + d_len)
    var reserved = header.read_u16()
    if reserved != 0:
        raise invalid_transform("non-zero reserved field in transformed glyf")
    var option_flags = header.read_u16()
    if option_flags & ~0x0001 != 0:
        raise invalid_transform("unsupported optionFlags in transformed glyf")
    var has_overlap_bitmap = (option_flags & 0x0001) != 0
    var num_glyphs = header.read_u16()
    if num_glyphs == 0:
        raise invalid_transform("transformed glyf has zero glyphs")
    var index_format = header.read_u16()
    if index_format > 1:
        raise invalid_transform("invalid indexFormat in transformed glyf")
    var expected_loca = (num_glyphs + 1) * (2 if index_format == 0 else 4)
    if expected_loca_len != 0 and expected_loca_len != expected_loca:
        raise invalid_transform("loca origLength disagrees with glyf numGlyphs/indexFormat")
    if expected_loca > max_bytes:
        raise size_limit(max_bytes)

    var n_contour_size = header.read_u32()
    var n_points_size = header.read_u32()
    var flag_size = header.read_u32()
    var glyph_size = header.read_u32()
    var composite_size = header.read_u32()
    var bbox_size = header.read_u32()
    var instruction_size = header.read_u32()

    var nc_o = header.read_bytes(n_contour_size)
    var n_contour = Cursor(data, nc_o, nc_o + n_contour_size)
    var np_o = header.read_bytes(n_points_size)
    var n_points = Cursor(data, np_o, np_o + n_points_size)
    var fl_o = header.read_bytes(flag_size)
    var flags = Cursor(data, fl_o, fl_o + flag_size)
    var gs_o = header.read_bytes(glyph_size)
    var glyph_stream = Cursor(data, gs_o, gs_o + glyph_size)
    var co_o = header.read_bytes(composite_size)
    var composite = Cursor(data, co_o, co_o + composite_size)
    var bbox_o = header.read_bytes(bbox_size)
    var in_o = header.read_bytes(instruction_size)
    var instructions = Cursor(data, in_o, in_o + instruction_size)

    var overlap_o = 0
    if has_overlap_bitmap:
        var length = (num_glyphs + 7) // 8
        overlap_o = header.read_bytes(length)

    var bitmap_len = ((num_glyphs + 31) // 32) * 4
    if bbox_size < bitmap_len:
        raise invalid_transform("bboxStream shorter than bboxBitmap")
    var bbox_cursor = Cursor(data, bbox_o + bitmap_len, bbox_o + bbox_size)

    var align = 2 if index_format == 0 else 4
    var glyf_out = List[UInt8](capacity=min(min(d_len, 256 * 1024), max(max_bytes - expected_loca, 0)))
    var offsets = List[Int](capacity=num_glyphs + 1)
    var x_mins = List[Int](capacity=num_glyphs)
    var end_pts = List[Int]()
    var rle_flags = List[UInt8]()
    var x_coords = List[UInt8]()
    var y_coords = List[UInt8]()
    var lut = build_triplet_lut()
    var dp = data.unsafe_ptr()

    for glyph_id in range(num_glyphs):
        offsets.append(len(glyf_out))
        var contours = n_contour.read_i16()
        var has_bbox = (Int(dp[unsafe_offset=bbox_o + (glyph_id >> 3)]) & (0x80 >> (glyph_id & 7))) != 0

        if contours == 0:
            if has_bbox:
                raise invalid_transform("empty glyph must not have explicit bbox")
            x_mins.append(0)
            continue

        if contours > 0:
            var contour_count = contours
            end_pts.clear()
            var total_points = 0
            for _ in range(contour_count):
                var count = n_points.read_255_u16()
                if count == 0:
                    raise invalid_transform("empty contour in simple glyph")
                total_points += count
                if total_points > MAX_GLYPH_POINTS:
                    raise invalid_transform("invalid simple glyph point count")
                end_pts.append(total_points - 1)

            var overlap = has_overlap_bitmap and (
                (Int(dp[unsafe_offset=overlap_o + (glyph_id >> 3)]) & (0x80 >> (glyph_id & 7))) != 0
            )
            var computed = decode_simple_glyph_points(
                lut, total_points, overlap, flags, glyph_stream, rle_flags, x_coords, y_coords, data
            )

            var b0: Int
            var b1: Int
            var b2: Int
            var b3: Int
            if has_bbox:
                b0 = bbox_cursor.read_i16()
                b1 = bbox_cursor.read_i16()
                b2 = bbox_cursor.read_i16()
                b3 = bbox_cursor.read_i16()
            else:
                b0 = computed.x_min
                b1 = computed.y_min
                b2 = computed.x_max
                b3 = computed.y_max
            x_mins.append(b0)

            var instr_len = glyph_stream.read_255_u16()
            var instr_o = instructions.read_bytes(instr_len)
            # 10-byte glyph header + 2-byte instructionLength + endPts + payload slices.
            var record_len = 12 + len(end_pts) * 2 + instr_len + len(rle_flags) + len(x_coords) + len(y_coords)
            var padded_record_len = ((record_len + align - 1) // align) * align
            if len(glyf_out) + padded_record_len + expected_loca > max_bytes:
                raise size_limit(max_bytes)
            glyf_out.reserve(len(glyf_out) + padded_record_len)
            push_u16(glyf_out, contours)
            push_u16(glyf_out, b0)
            push_u16(glyf_out, b1)
            push_u16(glyf_out, b2)
            push_u16(glyf_out, b3)
            for e in range(len(end_pts)):
                push_u16(glyf_out, end_pts[e])
            push_u16(glyf_out, instr_len)
            for i in range(instr_len):
                glyf_out.append(dp[unsafe_offset=instr_o + i])
            append_bytes(glyf_out, rle_flags)
            append_bytes(glyf_out, x_coords)
            append_bytes(glyf_out, y_coords)
            pad_to(glyf_out, align)
        elif contours == -1:
            if not has_bbox:
                raise invalid_transform("composite glyph missing explicit bbox")
            var b0 = bbox_cursor.read_i16()
            var b1 = bbox_cursor.read_i16()
            var b2 = bbox_cursor.read_i16()
            var b3 = bbox_cursor.read_i16()
            x_mins.append(b0)

            push_u16(glyf_out, 0xFFFF)
            push_u16(glyf_out, b0)
            push_u16(glyf_out, b1)
            push_u16(glyf_out, b2)
            push_u16(glyf_out, b3)

            var have_instructions = False
            var comp_count = 0
            while True:
                comp_count += 1
                if comp_count > MAX_COMPOSITE_COMPONENTS:
                    raise invalid_transform("composite glyph exceeds component limit")
                var comp_flags = composite.read_u16()
                var glyph_index = composite.read_u16()
                if (comp_flags & COMP_WE_HAVE_INSTRUCTIONS) != 0:
                    have_instructions = True
                var arg_bytes = 4 if (comp_flags & COMP_ARG_1_AND_2_ARE_WORDS) != 0 else 2
                var scale_bytes: Int
                if (comp_flags & COMP_WE_HAVE_A_SCALE) != 0:
                    scale_bytes = 2
                elif (comp_flags & COMP_WE_HAVE_AN_X_AND_Y_SCALE) != 0:
                    scale_bytes = 4
                elif (comp_flags & COMP_WE_HAVE_A_TWO_BY_TWO) != 0:
                    scale_bytes = 8
                else:
                    scale_bytes = 0
                var payload_o = composite.read_bytes(arg_bytes + scale_bytes)
                push_u16(glyf_out, comp_flags)
                push_u16(glyf_out, glyph_index)
                for i in range(arg_bytes + scale_bytes):
                    glyf_out.append(dp[unsafe_offset=payload_o + i])
                if (comp_flags & COMP_MORE_COMPONENTS) == 0:
                    break

            if have_instructions:
                var instr_len = glyph_stream.read_255_u16()
                var instr_o = instructions.read_bytes(instr_len)
                if instr_len > 0xFFFF:
                    raise invalid_transform("composite instruction length overflow")
                push_u16(glyf_out, instr_len)
                for i in range(instr_len):
                    glyf_out.append(dp[unsafe_offset=instr_o + i])
            pad_to(glyf_out, align)
        else:
            raise invalid_transform("invalid negative contour count")

        if len(glyf_out) + expected_loca > max_bytes:
            raise size_limit(max_bytes)

    offsets.append(len(glyf_out))

    # Upgrade short loca to long loca only if re-encoded glyf exceeded 131,070 bytes.
    var final_index_format = index_format
    if index_format == 0 and len(glyf_out) > 0xFFFF * 2:
        final_index_format = 1
    var loca_len = len(offsets) * (2 if final_index_format == 0 else 4)
    if len(glyf_out) + loca_len > max_bytes:
        raise size_limit(max_bytes)
    var loca = List[UInt8](capacity=loca_len)
    if final_index_format == 0:
        for k in range(len(offsets)):
            var off = offsets[k]
            if (off & 1) != 0:
                raise invalid_transform("unaligned short loca offset")
            if off // 2 > 0xFFFF:
                raise invalid_transform("short loca offset overflow")
            push_u16(loca, off // 2)
    else:
        for k in range(len(offsets)):
            var off = offsets[k]
            if off > 0xFFFF_FFFF:
                raise invalid_transform("long loca offset overflow")
            push_u32(loca, off)

    var r = ReconstructedGlyf()
    r.glyf = glyf_out^
    r.loca = loca^
    r.index_format = final_index_format
    r.x_mins = x_mins^
    return r^


# Packed W3C WOFF2 5.2 Table 2 descriptor for one triplet flag index (0..=127):
# bits 0..=2 byte count (1..=4), 3..=5 layout (0 y8, 1 x8, 2 x4y4, 3 x8y8, 4 x12y12, 5 x16y16),
# 6 x_neg, 7 y_neg, 8..=18 delta_x, 19..=29 delta_y.
@always_inline
def triplet_spec(n_bytes: Int, layout: Int, x_neg: Bool, y_neg: Bool, dx: Int, dy: Int) -> UInt32:
    return UInt32(
        n_bytes | (layout << 3) | ((1 if x_neg else 0) << 6) | ((1 if y_neg else 0) << 7) | (dx << 8) | (dy << 19)
    )


def build_triplet_lut() -> List[UInt32]:
    var table = List[UInt32](length=128, fill=0)
    for i in range(128):
        var idx = i
        if idx < 10:
            table[i] = triplet_spec(1, 0, False, (idx & 1) == 0, 0, (idx >> 1) << 8)
        elif idx < 20:
            var k = idx - 10
            table[i] = triplet_spec(1, 1, (k & 1) == 0, False, (k >> 1) << 8, 0)
        elif idx < 84:
            var k = idx - 20
            table[i] = triplet_spec(
                1, 2, (k & 1) == 0, (k & 2) == 0, 1 + (((k >> 4) & 3) << 4), 1 + (((k >> 2) & 3) << 4)
            )
        elif idx < 120:
            var k = idx - 84
            var grp = k >> 2
            table[i] = triplet_spec(2, 3, (k & 1) == 0, (k & 2) == 0, 1 + (grp // 3) * 256, 1 + (grp % 3) * 256)
        elif idx < 124:
            var k = idx - 120
            table[i] = triplet_spec(3, 4, (k & 1) == 0, (k & 2) == 0, 0, 0)
        else:
            var k = idx - 124
            table[i] = triplet_spec(4, 5, (k & 1) == 0, (k & 2) == 0, 0, 0)
    return table^


struct Triplet(Copyable, Movable):
    var dx: Int
    var dy: Int
    var on_curve: Bool

    def __init__(out self, dx: Int, dy: Int, on_curve: Bool):
        self.dx = dx
        self.dy = dy
        self.on_curve = on_curve


def decode_triplet(lut: List[UInt32], flag: Int, mut glyph_stream: Cursor) raises -> Triplet:
    """Decodes one WOFF2 simple-glyph coordinate triplet (W3C WOFF2 5.2 Table 2)."""
    var spec = Int(lut[flag & 0x7F])
    var on_curve = (flag & 0x80) == 0
    var n_bytes = spec & 0x07
    var layout = (spec >> 3) & 0x07
    var s = glyph_stream.read_bytes(n_bytes)
    var p = glyph_stream.data
    var rx: Int
    var ry: Int
    if n_bytes == 1:
        var b0 = Int(p[unsafe_offset=s])
        if layout == 0:
            rx = 0
            ry = b0
        elif layout == 1:
            rx = b0
            ry = 0
        else:
            rx = b0 >> 4
            ry = b0 & 0x0F
    elif n_bytes == 2:
        rx = Int(p[unsafe_offset=s])
        ry = Int(p[unsafe_offset=s + 1])
    elif n_bytes == 3:
        var b0 = Int(p[unsafe_offset=s])
        var b1 = Int(p[unsafe_offset=s + 1])
        var b2 = Int(p[unsafe_offset=s + 2])
        rx = (b0 << 4) | (b1 >> 4)
        ry = ((b1 & 0x0F) << 8) | b2
    else:
        rx = (Int(p[unsafe_offset=s]) << 8) | Int(p[unsafe_offset=s + 1])
        ry = (Int(p[unsafe_offset=s + 2]) << 8) | Int(p[unsafe_offset=s + 3])
    var dx_mag = ((spec >> 8) & 0x7FF) + rx
    var dy_mag = ((spec >> 19) & 0x7FF) + ry
    var dx = -dx_mag if (spec & (1 << 6)) != 0 else dx_mag
    var dy = -dy_mag if (spec & (1 << 7)) != 0 else dy_mag
    return Triplet(dx, dy, on_curve)


@always_inline
def encode_delta(
    delta: Int, short_bit: Int, same_or_pos_bit: Int, mut coords: List[UInt8], overflow_msg: String
) raises -> Int:
    if delta == 0:
        return same_or_pos_bit
    elif delta >= 1 and delta <= 255:
        coords.append(UInt8(delta))
        return short_bit | same_or_pos_bit
    elif delta >= -255 and delta <= -1:
        coords.append(UInt8(-delta))
        return short_bit
    else:
        if delta < -32768 or delta > 32767:
            raise invalid_transform(overflow_msg)
        push_u16(coords, delta & 0xFFFF)
        return 0


@always_inline
def flush_flag_run(mut out: List[UInt8], flag: Int, run_len: Int):
    if run_len == 0:
        return
    elif run_len == 1:
        out.append(UInt8(flag))
    elif run_len == 2:
        out.append(UInt8(flag))
        out.append(UInt8(flag))
    else:
        out.append(UInt8(flag | TT_REPEAT))
        out.append(UInt8(run_len - 1))


@fieldwise_init
struct BBox(Copyable, Movable):
    var x_min: Int
    var y_min: Int
    var x_max: Int
    var y_max: Int


def decode_simple_glyph_points(
    lut: List[UInt32],
    total_points: Int,
    overlap_simple: Bool,
    mut flags: Cursor,
    mut glyph_stream: Cursor,
    mut rle_flags: List[UInt8],
    mut x_coords: List[UInt8],
    mut y_coords: List[UInt8],
    data: List[UInt8],
) raises -> BBox:
    """Decodes, validates, bounds-computes, and encodes one simple glyph's points in a single pass."""
    rle_flags.clear()
    x_coords.clear()
    y_coords.clear()
    if total_points == 0:
        return BBox(0, 0, 0, 0)

    var flag_o = flags.read_bytes(total_points)
    var x = 0
    var y = 0
    var x_min = 0x7FFFFFFF
    var y_min = 0x7FFFFFFF
    var x_max = -0x80000000
    var y_max = -0x80000000
    var run_flag = 0
    var run_len = 0
    var dp = data.unsafe_ptr()

    for i in range(total_points):
        var flag = Int(dp[unsafe_offset=flag_o + i])
        var t = decode_triplet(lut, flag, glyph_stream)
        x += t.dx
        y += t.dy
        if x < -32768 or x > 32767 or y < -32768 or y > 32767:
            raise invalid_transform("glyph coordinate outside i16 range")
        x_min = min(x_min, x)
        y_min = min(y_min, y)
        x_max = max(x_max, x)
        y_max = max(y_max, y)

        var f = TT_ON_CURVE if t.on_curve else 0
        if i == 0 and overlap_simple:
            f |= TT_OVERLAP_SIMPLE
        f |= encode_delta(t.dx, TT_X_SHORT, TT_X_SAME_OR_POS, x_coords, "glyph dx delta outside i16 range")
        f |= encode_delta(t.dy, TT_Y_SHORT, TT_Y_SAME_OR_POS, y_coords, "glyph dy delta outside i16 range")

        if run_len > 0 and f == run_flag and run_len < 256:
            run_len += 1
        else:
            flush_flag_run(rle_flags, run_flag, run_len)
            run_flag = f
            run_len = 1
    flush_flag_run(rle_flags, run_flag, run_len)
    return BBox(x_min, y_min, x_max, y_max)


def extract_untransformed_xmins(
    glyf: List[UInt8], loca: List[UInt8], num_glyphs: Int, index_format: Int
) raises -> List[Int]:
    """Extracts per-glyph `xMin` values from untransformed `glyf` and `loca` tables (needed when a
    WOFF2 transforms `hmtx` while leaving `glyf` untransformed)."""
    if index_format > 1:
        raise invalid_transform("invalid head.indexToLocFormat for hmtx")
    var stride = 2 if index_format == 0 else 4
    var need = (num_glyphs + 1) * stride
    if len(loca) < need:
        raise invalid_transform("loca table too short for numGlyphs")
    var x_mins = List[Int](capacity=num_glyphs)
    for g in range(num_glyphs):
        var start = _read_loca(loca, g, stride, index_format)
        var end = _read_loca(loca, g + 1, stride, index_format)
        if start > end or end > len(glyf):
            raise invalid_transform("loca offset out of glyf bounds")
        if start == end:
            x_mins.append(0)
        else:
            if end - start < 10:
                raise invalid_transform("glyf entry shorter than 10-byte header")
            var v = (Int(glyf[start + 2]) << 8) | Int(glyf[start + 3])
            x_mins.append(v - 0x10000 if v >= 0x8000 else v)
    return x_mins^


@always_inline
def _read_loca(loca: List[UInt8], g: Int, stride: Int, index_format: Int) -> Int:
    var pos = g * stride
    if index_format == 0:
        return ((Int(loca[pos]) << 8) | Int(loca[pos + 1])) * 2
    return (Int(loca[pos]) << 24) | (Int(loca[pos + 1]) << 16) | (Int(loca[pos + 2]) << 8) | Int(loca[pos + 3])


def reconstruct_hmtx(
    data: List[UInt8],
    d_off: Int,
    d_len: Int,
    hhea: List[UInt8],
    h_off: Int,
    h_len: Int,
    maxp: List[UInt8],
    m_off: Int,
    m_len: Int,
    x_mins: List[Int],
    max_bytes: Int,
) raises -> List[UInt8]:
    """Reconstructs a standard SFNT `hmtx` table from a WOFF2-transformed `hmtx` stream (5.4)."""
    if h_len < 36:
        raise invalid_transform("hhea table shorter than 36 bytes")
    if m_len < 6:
        raise invalid_transform("maxp table shorter than 6 bytes")
    var num_h_metrics = (Int(hhea[h_off + 34]) << 8) | Int(hhea[h_off + 35])
    var num_glyphs = (Int(maxp[m_off + 4]) << 8) | Int(maxp[m_off + 5])
    if num_h_metrics == 0 or num_h_metrics > num_glyphs:
        raise invalid_transform("invalid hhea.numberOfHMetrics")
    if len(x_mins) != num_glyphs:
        raise invalid_transform("glyf numGlyphs disagrees with maxp.numGlyphs")

    var cur = Cursor(data, d_off, d_off + d_len)
    var flags = cur.read_u8()
    if (flags & ~0x03) != 0 or flags == 0:
        raise invalid_transform("invalid transformed hmtx flags")
    var proportional_from_xmin = (flags & 0x01) != 0
    var monospace_from_xmin = (flags & 0x02) != 0

    var mono_count = num_glyphs - num_h_metrics
    var prop_bytes = num_h_metrics * 2
    var mono_bytes = mono_count * 2
    var out_len = prop_bytes * 2 + mono_bytes
    if out_len > max_bytes:
        raise size_limit(max_bytes)

    var adv_o = cur.read_bytes(prop_bytes)
    var plsb_o = 0
    if not proportional_from_xmin:
        plsb_o = cur.read_bytes(prop_bytes)
    var mlsb_o = 0
    if not monospace_from_xmin:
        mlsb_o = cur.read_bytes(mono_bytes)

    if cur.remaining() != 0:
        raise invalid_transform("trailing bytes in transformed hmtx")

    var out = List[UInt8](capacity=out_len)
    var dp = data.unsafe_ptr()
    for i in range(num_h_metrics):
        out.append(dp[unsafe_offset=adv_o + 2 * i])
        out.append(dp[unsafe_offset=adv_o + 2 * i + 1])
        if proportional_from_xmin:
            push_u16(out, x_mins[i] & 0xFFFF)
        else:
            out.append(dp[unsafe_offset=plsb_o + 2 * i])
            out.append(dp[unsafe_offset=plsb_o + 2 * i + 1])
    if monospace_from_xmin:
        for i in range(num_h_metrics, num_glyphs):
            push_u16(out, x_mins[i] & 0xFFFF)
    else:
        for i in range(mono_bytes):
            out.append(dp[unsafe_offset=mlsb_o + i])
    return out^


struct ByteBatch(Movable):
    """Accumulates short big-endian writes in a 256-byte buffer before flushing to the output list."""

    var buf: List[UInt8]
    var length: Int

    def __init__(out self):
        self.buf = List[UInt8](length=256, fill=0)
        self.length = 0

    def push_array(mut self, mut out: List[UInt8], bytes: List[UInt8]):
        if self.length + len(bytes) > 256:
            self.flush(out)
        for i in range(len(bytes)):
            self.buf[self.length + i] = bytes[i]
        self.length += len(bytes)

    def push_slice(mut self, mut out: List[UInt8], bytes: List[UInt8]):
        self.flush(out)
        append_bytes(out, bytes)

    def flush(mut self, mut out: List[UInt8]):
        if self.length != 0:
            for i in range(self.length):
                out.append(self.buf[i])
            self.length = 0
