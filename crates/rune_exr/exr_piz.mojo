# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/piz.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PIZ decompression: bitmap LUT, canonical Huffman and the 2D Haar wavelet.

Deviation: only the general (non fast-path) Huffman decode loop and wavelet loop are ported; they define
the semantics the Rust fast paths must reproduce, so results are identical. Errors are `Error("<ExrError variant>")`.
"""

from std.os import abort
from std.bit import byte_swap
from rune_exr.exr_error import mem_limit_error, NEEDED_NONE, ISIZE_MAX
from rune_exr.exr_types import Channel

comptime BITMAP_SIZE: Int = 1 << 13
comptime LUT_SIZE: Int = 1 << 16
comptime HUF_ENCSIZE: Int = (1 << 16) + 1
comptime HUF_MAX_BITS: Int = 58
comptime HUF_DECBITS: Int = 14
comptime HUF_DECSIZE: Int = 1 << HUF_DECBITS
comptime SHORT_ZEROCODE_RUN: Int = 59
comptime LONG_ZEROCODE_RUN: Int = 63
comptime SHORTEST_LONG_RUN: Int = 2 + LONG_ZEROCODE_RUN - SHORT_ZEROCODE_RUN
comptime LONG_BIT: UInt64 = UInt64(1) << 63
comptime SPECIAL_BIT: UInt64 = UInt64(1) << 62
comptime SIZEOF_LONGCODE: Int = 16
comptime PIZ_TABLE_BYTES: Int = BITMAP_SIZE + LUT_SIZE * 2 + HUF_ENCSIZE * 8 + HUF_DECSIZE * 8 + HUF_DECSIZE * 4


@fieldwise_init
struct LongCode(Copyable, ImplicitlyCopyable):
    var code: UInt64
    var lit: Int
    var len: Int


struct PizScratch(Copyable):
    var lut: List[UInt16]
    var hcode: List[UInt64]
    var hdec: List[UInt64]
    var long_counts: List[Int]
    var long_syms: List[LongCode]
    var samples: List[UInt16]

    def __init__(out self):
        self.lut = List[UInt16](length=LUT_SIZE, fill=0)
        self.hcode = List[UInt64](length=HUF_ENCSIZE, fill=0)
        self.hdec = List[UInt64](length=HUF_DECSIZE, fill=0)
        self.long_counts = List[Int](length=HUF_DECSIZE, fill=0)
        self.long_syms = List[LongCode]()
        self.samples = List[UInt16]()


def _le_u16(src: List[UInt8], mut pos: Int) raises -> Int:
    if pos + 2 > len(src):
        raise Error("UnexpectedEof")
    var v = Int(src[pos]) | (Int(src[pos + 1]) << 8)
    pos += 2
    return v


def _le_u32(src: List[UInt8], mut pos: Int) raises -> Int:
    if pos + 4 > len(src):
        raise Error("UnexpectedEof")
    var v = Int(src[pos]) | (Int(src[pos + 1]) << 8) | (Int(src[pos + 2]) << 16) | (Int(src[pos + 3]) << 24)
    pos += 4
    return v


def reverse_lut_from_bitmap_window(
    min_nz: Int, src: List[UInt8], lo: Int, hi: Int, mut lut: List[UInt16]
) -> Int:
    """Builds the reverse LUT from the bitmap bytes `src[lo:hi]` located at byte index `min_nz`."""
    lut[0] = 0
    var k = 1
    var byte_idx = min_nz
    for i in range(lo, hi):
        var b = Int(src[i])
        if byte_idx == 0:
            b = b & ~1
        var base = byte_idx << 3
        while b != 0:
            var tz = 0
            while ((b >> tz) & 1) == 0:
                tz += 1
            lut[k] = UInt16((base + tz) & 0xFFFF)
            k += 1
            b &= b - 1
        byte_idx += 1
    return k - 1


struct TableBitReader:
    var pos: Int
    var buf: UInt64
    var bits: Int

    def __init__(out self):
        self.pos = 0
        self.buf = 0
        self.bits = 0

    def read_bits(mut self, src: List[UInt8], lo: Int, hi: Int, n: Int) raises -> Int:
        while self.bits < n:
            if lo + self.pos >= hi:
                raise Error("UnexpectedEof")
            self.buf = (self.buf << 8) | UInt64(src[lo + self.pos])
            self.pos += 1
            self.bits += 8
        self.bits -= n
        return Int((self.buf >> UInt64(self.bits)) & ((UInt64(1) << UInt64(n)) - 1))


def huf_unpack_enc_table(
    src: List[UInt8], lo: Int, hi: Int, im: Int, i_m: Int, mut hcode: List[UInt64]
) raises:
    for i in range(im, i_m + 1):
        hcode[i] = 0
    var reader = TableBitReader()
    var sym = im
    while sym <= i_m:
        var l = reader.read_bits(src, lo, hi, 6)
        if l >= SHORT_ZEROCODE_RUN:
            var run: Int
            if l == LONG_ZEROCODE_RUN:
                run = reader.read_bits(src, lo, hi, 8) + SHORTEST_LONG_RUN
            else:
                run = l - SHORT_ZEROCODE_RUN + 2
            var nxt = sym + run
            if nxt > i_m + 1:
                raise Error("InvalidData")
            sym = nxt
        else:
            hcode[sym] = UInt64(l)
            sym += 1
    if reader.pos != hi - lo:
        raise Error("TrailingData")


def huf_canonical_code_table(mut hcode: List[UInt64], im: Int, i_m: Int) raises:
    var counts = List[UInt64](length=HUF_MAX_BITS + 1, fill=0)
    var active = 0
    if i_m >= len(hcode):
        abort("huf_canonical_code_table: range outside table")
    var hp = hcode.unsafe_ptr()
    var cp = counts.unsafe_ptr()
    for i in range(im, i_m + 1):
        var l = Int(hp.unsafe_offset(i)[])
        if l > HUF_MAX_BITS:
            raise Error("InvalidData")
        if l > 0:
            cp.unsafe_offset(l)[] += 1
            active += 1
    if active == 0:
        raise Error("InvalidData")
    var code = UInt64(0)
    var i = HUF_MAX_BITS
    while i >= 1:
        var s = code + counts[i]
        if active >= 2 and (s & 1) != 0:
            raise Error("InvalidData")
        counts[i] = code
        code = s >> 1
        i -= 1
    if active >= 2 and code != 1:
        raise Error("InvalidData")
    for k in range(im, i_m + 1):
        var l = Int(hp.unsafe_offset(k)[])
        if l > 0:
            var assigned = cp.unsafe_offset(l)[]
            cp.unsafe_offset(l)[] = assigned + 1
            if assigned >= (UInt64(1) << UInt64(l)):
                raise Error("InvalidData")
            hp.unsafe_offset(k)[] = UInt64(l) | (assigned << 6)


def huf_build_dec_table(
    hcode: List[UInt64],
    im: Int,
    i_m: Int,
    mut hdec: List[UInt64],
    mut long_counts: List[Int],
    mut long_syms: List[LongCode],
    base_bytes: Int,
    max_bytes: Int,
) raises:
    if len(hdec) < HUF_DECSIZE or len(long_counts) < HUF_DECSIZE or i_m >= len(hcode):
        abort("huf_build_dec_table: table too small")
    var hdp = hdec.unsafe_ptr()
    var lcp = long_counts.unsafe_ptr()
    for i in range(HUF_DECSIZE):
        hdp.unsafe_offset(i)[] = 0
        lcp.unsafe_offset(i)[] = 0
    var total_long = 0
    var hcp = hcode.unsafe_ptr()
    for s in range(im, i_m + 1):
        var entry = hcp.unsafe_offset(s)[]
        var l = Int(entry & 63)
        if l > HUF_DECBITS:
            var prefix = Int((entry >> 6) >> UInt64(l - HUF_DECBITS))
            lcp.unsafe_offset(prefix)[] += 1
            total_long += 1
    var offset = 0
    for i in range(HUF_DECSIZE):
        var c = long_counts[i]
        if c > 0:
            hdec[i] = LONG_BIT | (UInt64(c) << 32) | UInt64(offset)
            long_counts[i] = offset
            offset += c
    var needed = base_bytes + total_long * SIZEOF_LONGCODE
    if needed > max_bytes:
        raise mem_limit_error(needed, max_bytes)
    while len(long_syms) < total_long:
        long_syms.append(LongCode(0, 0, 0))
    for sym in range(im, i_m + 1):
        var entry = hcp.unsafe_offset(sym)[]
        var l = Int(entry & 63)
        if l == 0:
            continue
        var code = entry >> 6
        if l > HUF_DECBITS:
            var prefix = Int(code >> UInt64(l - HUF_DECBITS))
            var dst_idx = long_counts[prefix]
            long_counts[prefix] += 1
            long_syms[dst_idx] = LongCode(code, sym, l)
        else:
            var shift = HUF_DECBITS - l
            var start = Int(code) << shift
            var span = 1 << shift
            var special = SPECIAL_BIT if (sym == i_m or sym > 65535) else UInt64(0)
            var packed = special | (UInt64(l) << 32) | UInt64(sym)
            hdp = hdec.unsafe_ptr()
            for j in range(start, start + span):
                if hdp.unsafe_offset(j)[] != 0:
                    raise Error("InvalidData")
            for j in range(start, start + span):
                hdp.unsafe_offset(j)[] = packed


struct HufBitReader:
    var full_bytes: Int
    var rem_bits: Int
    var byte_pos: Int
    var buf: UInt64
    var lc: Int
    var lo: Int  # data start offset in the source list
    var hi: Int

    def __init__(out self, lo: Int, hi: Int, n_bits: Int):
        self.full_bytes = n_bits >> 3
        self.rem_bits = n_bits & 7
        self.byte_pos = 0
        self.buf = 0
        self.lc = 0
        self.lo = lo
        self.hi = hi

    def refill(mut self, data: List[UInt8]):
        """Refills to 56..63 valid bits. Invariant: lc <= 63 and the low 64 - lc bits of buf are zero."""
        if self.lc >= 56:
            return
        if self.full_bytes - self.byte_pos >= 8:
            # One 8-byte big-endian load; keeps the 56..63 valid bits and zeroes the rest.
            var word = byte_swap(
                data.unsafe_ptr().unsafe_offset(self.lo + self.byte_pos).unsafe_bitcast[UInt64]()[]
            )
            self.buf |= word >> UInt64(self.lc)
            self.byte_pos += (63 - self.lc) >> 3
            self.lc |= 56
            self.buf &= ~UInt64(0) << UInt64(64 - self.lc)
        else:
            self._refill_tail(data)

    def _refill_tail(mut self, data: List[UInt8]):
        while self.lc <= 55 and self.byte_pos < self.full_bytes:
            var b = UInt64(data[self.lo + self.byte_pos])
            self.byte_pos += 1
            self.buf |= b << UInt64(56 - self.lc)
            self.lc += 8
        if self.rem_bits != 0 and self.byte_pos == self.full_bytes and self.lc + self.rem_bits <= 63:
            var top = UInt64(Int(data[self.lo + self.byte_pos]) >> (8 - self.rem_bits))
            self.byte_pos += 1
            self.buf |= top << UInt64(64 - self.lc - self.rem_bits)
            self.lc += self.rem_bits

    def consume(mut self, n: Int):
        self.buf = self.buf << UInt64(n)
        self.lc -= n

    def bits_buf(self) -> UInt64:
        return self.buf

    def bit_count(self) -> Int:
        return self.lc

    def byte_offset(self) -> Int:
        return self.byte_pos


def decode_long_symbol(
    mut reader: HufBitReader, data: List[UInt8], entry: UInt64, long_syms: List[LongCode]
) raises -> Int:
    if reader.lc < HUF_DECBITS:
        raise Error("InvalidData")
    reader.consume(HUF_DECBITS)
    reader.refill(data)
    var start = Int(entry & 0xFFFFFFFF)
    var count = Int((entry >> 32) & 0x7FFFFFFF)
    for i in range(start, start + count):
        var cand = long_syms[i]
        var tail_len = cand.len - HUF_DECBITS
        if tail_len <= reader.lc:
            var tail_mask = (UInt64(1) << UInt64(tail_len)) - 1
            if (reader.buf >> UInt64(64 - tail_len)) == (cand.code & tail_mask):
                reader.consume(tail_len)
                return cand.lit
    raise Error("InvalidData")


def huf_decode(
    data: List[UInt8],
    lo: Int,
    hi: Int,
    n_bits: Int,
    rlc: Int,
    hdec: List[UInt64],
    long_syms: List[LongCode],
    mut out: List[UInt16],
    out_len: Int,
) raises:
    var n_bytes = (n_bits + 7) // 8
    var dlen = hi - lo
    if n_bytes > dlen:
        raise Error("UnexpectedEof")
    if n_bytes < dlen:
        raise Error("TrailingData")
    var reader = HufBitReader(lo, hi, n_bits)
    var out_pos = 0
    comptime FAST_SKIP_MASK: UInt64 = LONG_BIT | SPECIAL_BIT | 0xFFFF0000
    while out_pos < out_len:
        if out_len - out_pos >= 4 and reader.full_bytes - reader.byte_pos >= 8:
            var full_bytes = reader.full_bytes
            var byte_pos = reader.byte_pos
            var buf = reader.buf
            var lc = reader.lc
            var dptr = data.unsafe_ptr().unsafe_offset(lo)
            var hp = hdec.unsafe_ptr()
            var op = out.unsafe_ptr()
            if out_len > len(out) or len(hdec) < HUF_DECSIZE or lo + full_bytes > len(data):
                abort("huf_decode: buffer too small")
            var go = True
            while go and out_len - out_pos >= 4 and full_bytes - byte_pos >= 8:
                if lc < 56:
                    var word = byte_swap(dptr.unsafe_offset(byte_pos).unsafe_bitcast[UInt64]()[])
                    buf |= word >> UInt64(lc)
                    byte_pos += (63 - lc) >> 3
                    lc |= 56
                    buf &= ~UInt64(0) << UInt64(64 - lc)
                var k = 0
                while k < 4:
                    var entry = hp.unsafe_offset(Int(buf >> UInt64(64 - HUF_DECBITS)))[]
                    var lit = Int(entry & 0xFFFFFFFF)
                    var l = Int((entry >> 32) & 0xFF)
                    if (entry & FAST_SKIP_MASK) != 0 or lit == rlc or l == 0 or l > HUF_DECBITS:
                        go = False
                        break
                    op.unsafe_offset(out_pos)[] = UInt16(lit)
                    buf = buf << UInt64(l)
                    lc -= l
                    out_pos += 1
                    k += 1
            reader.byte_pos = byte_pos
            reader.buf = buf
            reader.lc = lc
            if out_pos == out_len:
                break
        if reader.lc < HUF_DECBITS + 8:
            reader.refill(data)
        if reader.lc == 0:
            raise Error("UnexpectedEof")
        var idx = Int(reader.buf >> UInt64(64 - HUF_DECBITS))
        var entry = hdec[idx]
        if entry == 0:
            raise Error("InvalidData")
        var lit: Int
        if (entry & LONG_BIT) == 0:
            var l = Int((entry >> 32) & 0xFF)
            if l > reader.lc:
                raise Error("UnexpectedEof")
            reader.consume(l)
            lit = Int(entry & 0xFFFFFFFF)
        else:
            lit = decode_long_symbol(reader, data, entry, long_syms)
        if lit == rlc:
            if reader.lc < 8:
                reader.refill(data)
            if reader.lc < 8 or out_pos == 0:
                raise Error("InvalidData")
            var repeat = Int(reader.buf >> 56)
            reader.consume(8)
            var end = out_pos + repeat
            if end > out_len:
                raise Error("InvalidData")
            var prev = out[out_pos - 1]
            for j in range(out_pos, end):
                out[j] = prev
            out_pos = end
        else:
            if lit > 65535:
                raise Error("InvalidData")
            out[out_pos] = UInt16(lit)
            out_pos += 1
    if reader.lc != 0 or reader.byte_pos != dlen:
        raise Error("TrailingData")


@always_inline
def _wdec14(l: Int, h: Int) -> Tuple[Int, Int]:
    var ls = l - 0x10000 if l >= 0x8000 else l
    var hi = h - 0x10000 if h >= 0x8000 else h
    var ai = ls + (hi & 1) + (hi >> 1)
    return (ai & 0xFFFF, (ai - hi) & 0xFFFF)


@always_inline
def _wdec16(l: Int, h: Int) -> Tuple[Int, Int]:
    var bb = (l - (h >> 1)) & 0xFFFF
    var aa = (h + bb - 0x8000) & 0xFFFF
    return (aa, bb)


@always_inline
def _wdec(use14: Bool, l: Int, h: Int) -> Tuple[Int, Int]:
    if use14:
        return _wdec14(l, h)
    return _wdec16(l, h)


def wav2_decode(
    mut buf: List[UInt16], base: Int, nx: Int, ox: Int, ny: Int, oy: Int, max_val: Int
):
    if nx <= 0 or ny <= 0:
        return
    var last = base + (ny - 1) * oy + (nx - 1) * ox
    if base < 0 or last >= len(buf):
        abort("wav2_decode: range outside buffer")
    if max_val < (1 << 14):
        _wav2_decode_impl[True](buf, base, nx, ox, ny, oy)
    else:
        _wav2_decode_impl[False](buf, base, nx, ox, ny, oy)


@always_inline
def _wd[use14: Bool](l: Int, h: Int, mut a: Int, mut b: Int):
    comptime if use14:
        var ls = l - 0x10000 if l >= 0x8000 else l
        var hi = h - 0x10000 if h >= 0x8000 else h
        var ai = ls + (hi & 1) + (hi >> 1)
        a = ai & 0xFFFF
        b = (ai - hi) & 0xFFFF
    else:
        var bb = (l - (h >> 1)) & 0xFFFF
        b = bb
        a = (h + bb - 0x8000) & 0xFFFF


def _wav2_decode_impl[use14: Bool](
    mut buf: List[UInt16], base: Int, nx: Int, ox: Int, ny: Int, oy: Int
):
    var bp = buf.unsafe_ptr()
    var n = min(nx, ny)
    var p = 1
    while p <= n:
        p = p << 1
    var p2 = p >> 1
    p = p2 >> 1
    while p >= 1:
        var p_oy = p * oy
        var p_ox = p * ox
        var p2_ox = p2 * ox
        var py = 0
        while py + p2 <= ny:
            var row0 = base + py * oy
            var row1 = row0 + p_oy
            var px = 0
            var x_off = 0
            while px + p2 <= nx:
                var i00 = row0 + x_off
                var i10 = i00 + p_ox
                var i01 = row1 + x_off
                var i11 = i01 + p_ox
                var v00 = Int(bp.unsafe_offset(i00)[])
                var v10 = Int(bp.unsafe_offset(i10)[])
                var v01 = Int(bp.unsafe_offset(i01)[])
                var v11 = Int(bp.unsafe_offset(i11)[])
                var a0 = 0
                var b0 = 0
                var a1 = 0
                var b1 = 0
                _wd[use14](v00, v01, a0, b0)
                _wd[use14](v10, v11, a1, b1)
                var r00 = 0
                var r10 = 0
                var r01 = 0
                var r11 = 0
                _wd[use14](a0, a1, r00, r10)
                _wd[use14](b0, b1, r01, r11)
                bp.unsafe_offset(i00)[] = UInt16(r00)
                bp.unsafe_offset(i10)[] = UInt16(r10)
                bp.unsafe_offset(i01)[] = UInt16(r01)
                bp.unsafe_offset(i11)[] = UInt16(r11)
                x_off += p2_ox
                px += p2
            if (nx & p) != 0:
                var a = row0 + x_off
                var b = row1 + x_off
                var ra = 0
                var rb = 0
                _wd[use14](Int(bp.unsafe_offset(a)[]), Int(bp.unsafe_offset(b)[]), ra, rb)
                bp.unsafe_offset(a)[] = UInt16(ra)
                bp.unsafe_offset(b)[] = UInt16(rb)
            py += p2
        if (ny & p) != 0:
            var row0 = base + py * oy
            var px = 0
            var x_off = 0
            while px + p2 <= nx:
                var i00 = row0 + x_off
                var i10 = i00 + p_ox
                var ra = 0
                var rb = 0
                _wd[use14](Int(bp.unsafe_offset(i00)[]), Int(bp.unsafe_offset(i10)[]), ra, rb)
                bp.unsafe_offset(i00)[] = UInt16(ra)
                bp.unsafe_offset(i10)[] = UInt16(rb)
                x_off += p2_ox
                px += p2
        p2 = p
        p = p >> 1


def decompress_piz(
    packed: List[UInt8],
    width: Int,
    lines_in_chunk: Int,
    channels: List[Channel],
    mut out: List[UInt8],
    out_len: Int,
    mut scratch: PizScratch,
    max_bytes: Int,
) raises:
    """Decompresses into `out[0:out_len]` (`out` must already hold at least `out_len` bytes)."""
    if out_len % 2 != 0 or out_len > max_bytes:
        raise Error("InvalidData")
    var samples_bytes = out_len
    var total_u16 = samples_bytes // 2
    var base_bytes = PIZ_TABLE_BYTES + samples_bytes
    if base_bytes > max_bytes:
        raise mem_limit_error(base_bytes, max_bytes)

    var pos = 0
    var min_nz = _le_u16(packed, pos)
    var max_nz = _le_u16(packed, pos)
    var is_empty_sentinel = max_nz == 0 and (min_nz == BITMAP_SIZE or min_nz == BITMAP_SIZE - 1)
    if not is_empty_sentinel and (min_nz > max_nz or max_nz >= BITMAP_SIZE):
        raise Error("InvalidData")

    var has_bitmap = min_nz <= max_nz
    var bm_lo = 0
    var bm_hi = 0
    if has_bitmap:
        var length = max_nz - min_nz + 1
        var end = pos + length
        if end > len(packed):
            raise Error("UnexpectedEof")
        bm_lo = pos
        bm_hi = end
        pos = end

    var huf_len_raw = _le_u32(packed, pos)
    if huf_len_raw >= 0x80000000:
        raise Error("InvalidData")
    var huf_len = huf_len_raw
    var huf_end = pos + huf_len
    if huf_end > len(packed):
        raise Error("UnexpectedEof")
    var huf_lo = pos
    if huf_end != len(packed):
        raise Error("TrailingData")

    var hpos = huf_lo
    var im = _le_u32(packed, hpos)
    var i_m = _le_u32(packed, hpos)
    var table_len = _le_u32(packed, hpos)
    var n_bits = _le_u32(packed, hpos)
    _ = _le_u32(packed, hpos)
    if im >= HUF_ENCSIZE or i_m >= HUF_ENCSIZE or im > i_m:
        raise Error("InvalidData")
    var table_end = hpos + table_len
    if table_end > huf_end:
        raise Error("UnexpectedEof")
    var table_lo = hpos
    var data_lo = table_end
    var n_bytes = (n_bits + 7) // 8
    var data_len = huf_end - data_lo
    if n_bytes > data_len:
        raise Error("UnexpectedEof")
    if n_bytes != data_len:
        raise Error("TrailingData")

    var max_val = 0
    if has_bitmap:
        max_val = reverse_lut_from_bitmap_window(min_nz, packed, bm_lo, bm_hi, scratch.lut)
    else:
        scratch.lut[0] = 0

    while len(scratch.samples) < total_u16:
        scratch.samples.append(0)

    huf_unpack_enc_table(packed, table_lo, table_end, im, i_m, scratch.hcode)
    huf_canonical_code_table(scratch.hcode, im, i_m)
    huf_build_dec_table(
        scratch.hcode, im, i_m, scratch.hdec, scratch.long_counts, scratch.long_syms, base_bytes, max_bytes
    )
    huf_decode(packed, data_lo, huf_end, n_bits, i_m, scratch.hdec, scratch.long_syms, scratch.samples, total_u16)

    var ch_base = 0
    for c in range(len(channels)):
        var stride = channels[c].pixel_type.u16_count()
        for lane in range(stride):
            wav2_decode(scratch.samples, ch_base + lane, width, stride, lines_in_chunk, width * stride, max_val)
        ch_base += width * lines_in_chunk * stride

    var dst_pos = 0
    for y in range(lines_in_chunk):
        var base = 0
        for c in range(len(channels)):
            var row_u16 = width * channels[c].pixel_type.u16_count()
            var src_start = base + y * row_u16
            if dst_pos + row_u16 * 2 > len(out) or src_start + row_u16 > len(scratch.samples):
                abort("piz: row out of range")
            var sp = scratch.samples.unsafe_ptr().unsafe_offset(src_start)
            var lp = scratch.lut.unsafe_ptr()
            var op = out.unsafe_ptr().unsafe_offset(dst_pos)
            var bad = False
            for k in range(row_u16):
                var sym = Int(sp.unsafe_offset(k)[])
                if sym > max_val:
                    bad = True
                    break
                var mapped = Int(lp.unsafe_offset(sym)[])
                op.unsafe_offset(2 * k)[] = UInt8(mapped & 0xFF)
                op.unsafe_offset(2 * k + 1)[] = UInt8(mapped >> 8)
            if bad:
                raise Error("InvalidData")
            dst_pos += row_u16 * 2
            base += row_u16 * lines_in_chunk
