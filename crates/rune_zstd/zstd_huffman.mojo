# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/huffman.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 8878 4.2 canonical Huffman literal decoding (direct and FSE-compressed weights, 1 and 4 streams).
Deviation: the unrolled 4-symbol fast loops are not ported; the general loop gives identical results."""

from rune_zstd.zstd_fse import FseEntry, RevBitReader, fse_read

comptime MAX_HUFF_BITS: Int = 11
comptime MAX_FSE_WEIGHT_SYM: Int = 12
comptime MAX_FSE_WEIGHT_LOG: Int = 6
comptime MAX_EXPLICIT_WEIGHTS: Int = 255


def _next_pow2(x: Int) -> Int:
    var p = 1
    while p < x:
        p <<= 1
    return p


def _is_pow2(x: Int) -> Bool:
    return x > 0 and (x & (x - 1)) == 0


def _trailing_zeros(x: Int) -> Int:
    var n = 0
    var v = x
    while v > 0 and (v & 1) == 0:
        v >>= 1
        n += 1
    return n


struct HuffTable(Copyable):
    """Flat prefix table; entries are `(symbol << 8) | nb_bits`. `max_bits == 0` means empty."""

    var max_bits: Int
    var entries: List[Int]

    def __init__(out self):
        self.max_bits = 0
        self.entries = List[Int]()

    def clear(mut self):
        self.max_bits = 0
        self.entries.clear()

    def is_empty(self) -> Bool:
        return self.max_bits == 0

    def build_codes(self) -> List[Int]:
        """`(code << 8) | nb` per symbol (256 entries) for building test streams."""
        var codes = List[Int](length=256, fill=0)
        var mb = self.max_bits
        for idx in range(len(self.entries)):
            var entry = self.entries[idx]
            var sym = entry >> 8
            var nb = entry & 0xFF
            codes[sym] = ((idx >> (mb - nb)) << 8) | nb
        return codes^

    def build_from_weights(mut self, weights: List[Int]) raises:
        """Leaves `self` unchanged on error."""
        var n = len(weights)
        if n == 0 or n > MAX_EXPLICIT_WEIGHTS:
            raise Error("InvalidHuffmanTable")
        var weight_sum = 0
        for i in range(n):
            var w = weights[i]
            if w > MAX_HUFF_BITS:
                raise Error("InvalidHuffmanTable")
            if w > 0:
                weight_sum += 1 << (w - 1)
        if weight_sum == 0:
            raise Error("InvalidHuffmanTable")
        var next_pow2 = _next_pow2(weight_sum)
        var last_pow = weight_sum if next_pow2 == weight_sum else next_pow2 - weight_sum
        if not _is_pow2(last_pow):
            raise Error("InvalidHuffmanTable")
        var total = weight_sum + last_pow
        var max_bits = _trailing_zeros(total)
        if max_bits == 0 or max_bits > MAX_HUFF_BITS:
            raise Error("InvalidHuffmanTable")
        var last_weight = _trailing_zeros(last_pow) + 1
        var count = n + 1
        var all_weights = List[Int]()
        for i in range(n):
            all_weights.append(weights[i])
        all_weights.append(last_weight)

        var rank_count = List[Int](length=12, fill=0)
        for i in range(count):
            rank_count[all_weights[i]] += 1
        if rank_count[1] < 2 or (rank_count[1] & 1) != 0:
            raise Error("InvalidHuffmanTable")
        var rank_idx = List[Int](length=12, fill=0)
        var idx = 0
        for w in range(1, max_bits + 1):
            rank_idx[w] = idx
            idx += rank_count[w] << (w - 1)
        var size = 1 << max_bits
        if idx != size:
            raise Error("InvalidHuffmanTable")
        self.entries.resize(size, 0)
        for sym in range(count):
            var w = all_weights[sym]
            if w == 0:
                continue
            var span = 1 << (w - 1)
            var nb = max_bits + 1 - w
            var entry = (sym << 8) | nb
            var start = rank_idx[w]
            for k in range(start, start + span):
                self.entries[k] = entry
            rank_idx[w] = start + span
        self.max_bits = max_bits

    def read_into(mut self, input: List[UInt8]) raises -> Int:
        """Reads a tree description; returns the header bytes consumed."""
        if len(input) == 0:
            raise Error("InvalidHuffmanTable")
        var header = Int(input[0])
        if header >= 128:
            var count = header - 127
            var byte_len = (count + 1) // 2
            if 1 + byte_len > len(input):
                raise Error("InvalidHuffmanTable")
            var weights = List[Int]()
            for i in range(count):
                var b = Int(input[1 + i // 2])
                weights.append((b >> 4) if (i & 1) == 0 else (b & 0x0F))
            self.build_from_weights(weights)
            return 1 + byte_len

        var comp_len = header
        if comp_len == 0:
            raise Error("InvalidHuffmanTable")
        if 1 + comp_len > len(input):
            raise Error("InvalidHuffmanTable")
        var body = List[UInt8]()
        for i in range(comp_len):
            body.append(input[1 + i])
        var rd = fse_read(body, MAX_FSE_WEIGHT_SYM, MAX_FSE_WEIGHT_LOG)
        var fse_log = rd.accuracy_log
        var used = rd.consumed
        if used > len(body):
            raise Error("InvalidHuffmanTable")
        var stream = List[UInt8]()
        for i in range(used, len(body)):
            stream.append(body[i])
        var br: RevBitReader
        try:
            br = RevBitReader(stream)
        except:
            raise Error("InvalidHuffmanTable")
        var s1: Int
        var s2: Int
        try:
            s1 = br.read_bits(fse_log)
            s2 = br.read_bits(fse_log)
        except:
            raise Error("InvalidHuffmanTable")
        var fse_size = len(rd.entries)
        var weights = List[Int]()
        while True:
            if s1 >= fse_size:
                raise Error("InvalidHuffmanTable")
            var e1 = rd.entries[s1]
            if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                raise Error("InvalidHuffmanTable")
            weights.append(e1.symbol)
            if br.remaining() < e1.nb_bits:
                if s2 >= fse_size:
                    raise Error("InvalidHuffmanTable")
                var e2 = rd.entries[s2]
                if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                    raise Error("InvalidHuffmanTable")
                weights.append(e2.symbol)
                break
            var extra1: Int
            try:
                extra1 = br.read_bits(e1.nb_bits)
            except:
                raise Error("InvalidHuffmanTable")
            s1 = e1.baseline + extra1

            if s2 >= fse_size:
                raise Error("InvalidHuffmanTable")
            var e2 = rd.entries[s2]
            if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                raise Error("InvalidHuffmanTable")
            weights.append(e2.symbol)
            if br.remaining() < e2.nb_bits:
                if s1 >= fse_size:
                    raise Error("InvalidHuffmanTable")
                var e1_last = rd.entries[s1]
                if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                    raise Error("InvalidHuffmanTable")
                weights.append(e1_last.symbol)
                break
            var extra2: Int
            try:
                extra2 = br.read_bits(e2.nb_bits)
            except:
                raise Error("InvalidHuffmanTable")
            s2 = e2.baseline + extra2
        self.build_from_weights(weights)
        return 1 + comp_len

    def _decode_into(self, mut br: RevBitReader, mut dst: List[UInt8], dst_start: Int, dst_len: Int) raises:
        """Decode exactly `dst_len` symbols into dst[dst_start..dst_start+dst_len]."""
        var mb = self.max_bits
        if mb == 0:
            raise Error("MissingHuffmanTable")
        var decoded = 0
        if br.fast:
            # Fast paths (RevBitReader.refill_56 guarantees >= 57 buffered bits; 4 * 11 = 44 <= 57).
            var ep = self.entries.unsafe_ptr()
            var dp = dst.unsafe_ptr().unsafe_offset(dst_start)
            while decoded + 4 <= dst_len and br.can_fast_refill():
                br.refill_56()
                for k in range(4):
                    var entry = ep.unsafe_offset(br.peek_buffered(mb))[]
                    br.consume_buffered(entry & 0xFF)
                    dp.unsafe_offset(decoded + k)[] = UInt8(entry >> 8)
                decoded += 4
            while decoded < dst_len and br.can_fast_refill():
                br.refill_fast()
                var entry = ep.unsafe_offset(br.peek_buffered(mb))[]
                br.consume_buffered(entry & 0xFF)
                dp.unsafe_offset(decoded)[] = UInt8(entry >> 8)
                decoded += 1
        while not br.is_empty():
            if decoded >= dst_len:
                raise Error("InvalidHuffmanTable")
            var entry = self.entries[br.peek_padded(mb)]
            var nb = entry & 0xFF
            if nb == 0:
                raise Error("InvalidHuffmanTable")
            try:
                br.consume(nb)
            except:
                raise Error("InvalidHuffmanTable")
            dst[dst_start + decoded] = UInt8(entry >> 8)
            decoded += 1
        if decoded != dst_len:
            raise Error("InvalidHuffmanTable")

    def decode_stream(self, stream: List[UInt8], mut out: List[UInt8], expected: Int, fast: Bool = True) raises:
        """Decode one stream of exactly `expected` bytes, appending to `out`."""
        if self.max_bits == 0:
            raise Error("MissingHuffmanTable")
        var br = RevBitReader(stream, fast)
        var base = len(out)
        for _ in range(expected):
            out.append(0)
        self._decode_into(br, out, base, expected)

    def decode_four_streams(
        self, streams: List[UInt8], mut out: List[UInt8], regen: Int, fast: Bool = True
    ) raises:
        if self.max_bits == 0:
            raise Error("MissingHuffmanTable")
        if regen < 6 or len(streams) < 10:
            raise Error("InvalidLiterals")
        var s1 = Int(streams[0]) | (Int(streams[1]) << 8)
        var s2 = Int(streams[2]) | (Int(streams[3]) << 8)
        var s3 = Int(streams[4]) | (Int(streams[5]) << 8)
        if s1 == 0 or s2 == 0 or s3 == 0:
            raise Error("InvalidLiterals")
        var p0 = 6
        var p1 = p0 + s1
        var p2 = p1 + s2
        var p3 = p2 + s3
        if p3 >= len(streams):
            raise Error("InvalidLiterals")
        var chunk = (regen + 3) // 4
        var last = regen - chunk * 3
        if last < 0:
            raise Error("InvalidLiterals")

        var b0 = List[UInt8]()
        for i in range(p0, p1):
            b0.append(streams[i])
        var b1 = List[UInt8]()
        for i in range(p1, p2):
            b1.append(streams[i])
        var b2 = List[UInt8]()
        for i in range(p2, p3):
            b2.append(streams[i])
        var b3 = List[UInt8]()
        for i in range(p3, len(streams)):
            b3.append(streams[i])
        var r0 = RevBitReader(b0, fast)
        var r1 = RevBitReader(b1, fast)
        var r2 = RevBitReader(b2, fast)
        var r3 = RevBitReader(b3, fast)

        var base = len(out)
        for _ in range(regen):
            out.append(0)
        var done = 0
        if fast:
            # Interleaved fast loop over the four lanes.
            var ep = self.entries.unsafe_ptr()
            var dp = out.unsafe_ptr().unsafe_offset(base)
            var mb = self.max_bits
            while (
                done + 4 <= last
                and r0.can_fast_refill()
                and r1.can_fast_refill()
                and r2.can_fast_refill()
                and r3.can_fast_refill()
            ):
                r0.refill_56()
                r1.refill_56()
                r2.refill_56()
                r3.refill_56()
                for k in range(4):
                    var e0 = ep.unsafe_offset(r0.peek_buffered(mb))[]
                    r0.consume_buffered(e0 & 0xFF)
                    dp.unsafe_offset(done + k)[] = UInt8(e0 >> 8)
                    var e1 = ep.unsafe_offset(r1.peek_buffered(mb))[]
                    r1.consume_buffered(e1 & 0xFF)
                    dp.unsafe_offset(chunk + done + k)[] = UInt8(e1 >> 8)
                    var e2 = ep.unsafe_offset(r2.peek_buffered(mb))[]
                    r2.consume_buffered(e2 & 0xFF)
                    dp.unsafe_offset(2 * chunk + done + k)[] = UInt8(e2 >> 8)
                    var e3 = ep.unsafe_offset(r3.peek_buffered(mb))[]
                    r3.consume_buffered(e3 & 0xFF)
                    dp.unsafe_offset(3 * chunk + done + k)[] = UInt8(e3 >> 8)
                done += 4
            while (
                done < last
                and r0.can_fast_refill()
                and r1.can_fast_refill()
                and r2.can_fast_refill()
                and r3.can_fast_refill()
            ):
                r0.refill_fast()
                r1.refill_fast()
                r2.refill_fast()
                r3.refill_fast()
                var e0 = ep.unsafe_offset(r0.peek_buffered(mb))[]
                r0.consume_buffered(e0 & 0xFF)
                dp.unsafe_offset(done)[] = UInt8(e0 >> 8)
                var e1 = ep.unsafe_offset(r1.peek_buffered(mb))[]
                r1.consume_buffered(e1 & 0xFF)
                dp.unsafe_offset(chunk + done)[] = UInt8(e1 >> 8)
                var e2 = ep.unsafe_offset(r2.peek_buffered(mb))[]
                r2.consume_buffered(e2 & 0xFF)
                dp.unsafe_offset(2 * chunk + done)[] = UInt8(e2 >> 8)
                var e3 = ep.unsafe_offset(r3.peek_buffered(mb))[]
                r3.consume_buffered(e3 & 0xFF)
                dp.unsafe_offset(3 * chunk + done)[] = UInt8(e3 >> 8)
                done += 1
        self._decode_into(r0, out, base + done, chunk - done)
        self._decode_into(r1, out, base + chunk + done, chunk - done)
        self._decode_into(r2, out, base + 2 * chunk + done, chunk - done)
        self._decode_into(r3, out, base + 3 * chunk + done, last - done)
