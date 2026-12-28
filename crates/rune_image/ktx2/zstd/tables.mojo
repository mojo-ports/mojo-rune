# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/ktx2/zstd/tables.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FSE, Huffman, and backwards-bitstream decoders for RFC 8878 Zstandard frames.

Deviations (Mojo 1.3 has no closures and no borrowed slices in this port):
- Rust `&[u8]` inputs are owned `List[UInt8]` values; sub-slices are copied by `sub_bytes` / `sub_tail`.
- `RevBitReader` owns its input copy instead of borrowing it.
- Rust `[i16; N]` and `[u32; N]` tables are `List[Int]` builder functions (`predef_*_table`, `*_base_table`, `*_bits_table`).
- All integers are `Int` (Rust u8/u16/u32 values widened); wrapping never happens in these fields.
- Rust `read_into_slice` (used only for the Huffman weight table) is `FseTable.read_into` on a local table.
- `consume` returns `Bool` instead of `Result` (the only caller maps the error to a fixed message).
"""


comptime MAX_FSE_LOG: Int = 9
comptime MAX_FSE_SIZE: Int = 512
comptime MAX_FSE_WEIGHT_LOG: Int = 6
comptime MAX_HUFF_BITS: Int = 11
comptime MAX_EXPLICIT_WEIGHTS: Int = 255


def zerr(msg: String) -> Error:
    """Rust `err(msg)`: `ImageError(format!("KTX2 zstd: {msg}"))`."""
    return Error("ImageError(\"KTX2 zstd: " + msg + "\")")


def predef_ll_table() -> List[Int]:
    return [
        4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1,
        1, -1, -1, -1, -1,
    ]


def predef_ml_table() -> List[Int]:
    return [
        1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
        1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1,
    ]


def predef_of_table() -> List[Int]:
    return [
        1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1,
    ]


def ll_base_table() -> List[Int]:
    return [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 40, 48, 64,
        128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536,
    ]


def ll_bits_table() -> List[Int]:
    return [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11,
        12, 13, 14, 15, 16,
    ]


def ml_base_table() -> List[Int]:
    return [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
        28, 29, 30, 31, 32, 33, 34, 35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027,
        2051, 4099, 8195, 16387, 32771, 65539,
    ]


def ml_bits_table() -> List[Int]:
    return [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ]


def floor_log2(x: Int) -> Int:
    """Index of the highest set bit of `x > 0` (Rust `BITS - 1 - leading_zeros`)."""
    var r = 0
    var v = x
    while v > 1:
        v >>= 1
        r += 1
    return r


def trailing_zeros(x: Int) -> Int:
    """Number of trailing zero bits of `x > 0`."""
    var r = 0
    var v = x
    while (v & 1) == 0:
        v >>= 1
        r += 1
    return r


def sub_bytes(data: List[UInt8], start: Int, end: Int, msg: String) raises -> List[UInt8]:
    """Rust `data.get(start..end)`, copied; `msg` is raised when the range is out of bounds."""
    if start < 0 or end < start or end > len(data):
        raise zerr(msg)
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(data[i])
    return out^


def sub_tail(data: List[UInt8], start: Int, msg: String) raises -> List[UInt8]:
    """Rust `data.get(start..)`, copied."""
    return sub_bytes(data, start, len(data), msg)


def peek_bits(input: List[UInt8], bit_pos: Int, n: Int) -> Int:
    """Rust `peek(bp, n)` from `FseTable::read_probs`: reads 4 bytes LE at `bp / 8`, missing bytes are zero."""
    if n == 0:
        return 0
    var byte = bit_pos // 8
    var shift = bit_pos % 8
    var v: UInt64 = 0
    for i in range(4):
        if byte + i < len(input):
            v |= UInt64(input[byte + i]) << UInt64(8 * i)
    var mask = (UInt64(1) << UInt64(n)) - 1
    return Int((v >> UInt64(shift)) & mask)


@fieldwise_init
struct FseEntry(Copyable, ImplicitlyCopyable):
    var symbol: Int
    var nb_bits: Int
    var baseline: Int


def fill_from_probs(probs: List[Int], accuracy_log: Int) raises -> List[FseEntry]:
    """Rust `FseTable::fill_from_probs`: spreads symbols over `1 << accuracy_log` states."""
    if accuracy_log > MAX_FSE_LOG or len(probs) > 256:
        raise zerr("FSE accuracy log out of range")
    var size = 1 << accuracy_log
    var mask = size - 1
    var step = (size >> 1) + (size >> 3) + 3
    var symbols = List[Int](length=size, fill=0)
    var next_state = List[Int](length=256, fill=0)
    var high = size
    var total = 0
    for sym in range(len(probs)):
        var p = probs[sym]
        if p == -1:
            if high == 0:
                raise zerr("FSE table overflow")
            high -= 1
            symbols[high] = sym
            next_state[sym] = 1
            total += 1
        elif p > 0:
            next_state[sym] = p
            total += p
        elif p < -1:
            raise zerr("invalid FSE probability")
    if total != size:
        raise zerr("FSE probability sum mismatch")
    var pos = 0
    for sym in range(len(probs)):
        var p = probs[sym]
        if p <= 0:
            continue
        for _ in range(p):
            while pos >= high:
                pos = (pos + step) & mask
            symbols[pos] = sym
            pos = (pos + step) & mask
            while pos >= high and high > 0:
                pos = (pos + step) & mask
    var out = List[FseEntry](length=size, fill=FseEntry(0, 0, 0))
    for i in range(size):
        var sym = symbols[i]
        var state = next_state[sym]
        if state == 0:
            raise zerr("corrupt FSE symbol state")
        next_state[sym] = state + 1
        var high_bit = floor_log2(state)
        var nb_bits = accuracy_log - high_bit if accuracy_log > high_bit else 0
        var baseline = (state << nb_bits) - size
        out[i] = FseEntry(sym, nb_bits, baseline)
    return out^


struct FseTable(Movable):
    """Rust `FseTable`: `accuracy_log` and the decoding entries (empty when unset)."""

    var accuracy_log: Int
    var entries: List[FseEntry]

    def __init__(out self):
        self.accuracy_log = 0
        self.entries = List[FseEntry]()

    def clear(mut self):
        self.accuracy_log = 0
        self.entries = List[FseEntry]()

    def is_empty(self) -> Bool:
        return len(self.entries) == 0

    def set_rle(mut self, symbol: Int):
        self.accuracy_log = 0
        self.entries = List[FseEntry]()
        self.entries.append(FseEntry(symbol, 0, 0))

    def from_probs_into(mut self, probs: List[Int], accuracy_log: Int) raises:
        if accuracy_log > MAX_FSE_LOG or len(probs) > 256:
            raise zerr("FSE accuracy log out of range")
        try:
            self.entries = fill_from_probs(probs, accuracy_log)
        except e:
            self.clear()
            raise e^
        self.accuracy_log = accuracy_log

    def read_into(mut self, input: List[UInt8], max_symbol: Int, max_log: Int) raises -> Int:
        """Rust `FseTable::read_into`: parses a normalised probability header; returns bytes consumed."""
        var parsed = read_probs(input, max_symbol, max_log)
        self.from_probs_into(parsed[2], parsed[0])
        return parsed[1]


def read_probs(input: List[UInt8], max_symbol: Int, max_log: Int) raises -> Tuple[Int, Int, List[Int]]:
    """Rust `FseTable::read_probs`. Returns `(accuracy_log, consumed_bytes, probs)` with `probs` trimmed to `count`."""
    if max_symbol >= 256:
        raise zerr("FSE table overflow")
    var total_bits = len(input) * 8
    if total_bits < 4:
        raise zerr("truncated FSE header")
    var probs = List[Int](length=256, fill=0)
    var bit_pos = 0
    var accuracy_log = peek_bits(input, bit_pos, 4) + 5
    bit_pos += 4
    if accuracy_log > max_log or accuracy_log > MAX_FSE_LOG:
        raise zerr("FSE accuracy log out of range")
    var remaining = (1 << accuracy_log) + 1
    var threshold = 1 << accuracy_log
    var nb_bits = accuracy_log + 1
    var count = 0
    var prev_zero = False
    while remaining > 1 and count <= max_symbol:
        if prev_zero:
            while True:
                if bit_pos + 2 > total_bits:
                    raise zerr("truncated FSE zero repeat")
                var rep = peek_bits(input, bit_pos, 2)
                bit_pos += 2
                for _ in range(rep):
                    if count <= max_symbol:
                        probs[count] = 0
                        count += 1
                if rep < 3:
                    break
            if count > max_symbol:
                break
        var small = 2 * threshold - 1 - remaining
        var low = peek_bits(input, bit_pos, nb_bits - 1)
        var value: Int
        if low < small:
            bit_pos += nb_bits - 1
            value = low
        else:
            var full = peek_bits(input, bit_pos, nb_bits)
            bit_pos += nb_bits
            value = full - small if full >= threshold else full
        if bit_pos > total_bits:
            raise zerr("truncated FSE probability table")
        var prob = value - 1
        if prob == -1:
            remaining -= 1
        else:
            remaining -= prob
        if remaining < 1:
            raise zerr("FSE probability underflow")
        probs[count] = prob
        count += 1
        prev_zero = prob == 0
        while remaining < threshold and nb_bits > 1:
            nb_bits -= 1
            threshold >>= 1
    if remaining != 1:
        raise zerr("incomplete FSE probability table")
    var consumed = (bit_pos + 7) // 8
    if consumed > len(input):
        raise zerr("FSE table overran input")
    var trimmed = List[Int](capacity=count)
    for i in range(count):
        trimmed.append(probs[i])
    return (accuracy_log, consumed, trimmed^)


struct HuffTable(Movable):
    """Rust `HuffTable`: flat prefix-lookup table, entry = `(symbol << 8) | nb_bits`. `max_bits == 0` when unset."""

    var max_bits: Int
    var entries: List[Int]

    def __init__(out self):
        self.max_bits = 0
        self.entries = List[Int]()

    def clear(mut self):
        self.max_bits = 0
        self.entries = List[Int]()

    def is_empty(self) -> Bool:
        return self.max_bits == 0

    def build_from_weights(mut self, weights: List[Int]) raises:
        var n = len(weights)
        if n == 0 or n > MAX_EXPLICIT_WEIGHTS:
            raise zerr("invalid Huffman weight count")
        var weight_sum = 0
        for i in range(n):
            var w = weights[i]
            if w > MAX_HUFF_BITS:
                raise zerr("Huffman weight exceeds 11")
            if w > 0:
                weight_sum += 1 << (w - 1)
        if weight_sum == 0:
            raise zerr("empty Huffman table")
        var next_pow2 = 1
        while next_pow2 < weight_sum:
            next_pow2 <<= 1
        var last_pow = weight_sum if next_pow2 == weight_sum else next_pow2 - weight_sum
        if (last_pow & (last_pow - 1)) != 0:
            raise zerr("non-power-of-two final Huffman weight")
        var last_weight = trailing_zeros(last_pow) + 1
        var total = weight_sum + last_pow
        var max_bits = trailing_zeros(total)
        if max_bits == 0 or max_bits > MAX_HUFF_BITS:
            raise zerr("Huffman max_bits out of range")
        var all_weights = List[Int](capacity=n + 1)
        for i in range(n):
            all_weights.append(weights[i])
        all_weights.append(last_weight)
        var count = n + 1
        var rank_count = List[Int](length=13, fill=0)
        for i in range(count):
            rank_count[all_weights[i]] += 1
        var rank_idx = List[Int](length=13, fill=0)
        var idx = 0
        for w in range(1, max_bits + 1):
            rank_idx[w] = idx
            idx += rank_count[w] << (w - 1)
        var size = 1 << max_bits
        if idx != size:
            raise zerr("Huffman canonical table size mismatch")
        var entries = List[Int](length=size, fill=0)
        for sym in range(count):
            var w = all_weights[sym]
            if w == 0:
                continue
            var span = 1 << (w - 1)
            var nb = max_bits + 1 - w
            var entry = (sym << 8) | nb
            var start = rank_idx[w]
            for j in range(start, start + span):
                entries[j] = entry
            rank_idx[w] = start + span
        self.entries = entries^
        self.max_bits = max_bits

    def read_into(mut self, input: List[UInt8]) raises -> Int:
        """Rust `HuffTable::read_into`: parses the weight header (direct or FSE-coded). Returns bytes consumed."""
        if len(input) == 0:
            raise zerr("empty Huffman header")
        var header = Int(input[0])
        if header >= 128:
            var count = header - 127
            var byte_len = (count + 1) // 2
            var body = sub_bytes(input, 1, 1 + byte_len, "truncated direct Huffman weights")
            var weights = List[Int](capacity=count)
            for i in range(count):
                var b = Int(body[i // 2])
                weights.append(b >> 4 if i % 2 == 0 else b & 0xF)
            self.build_from_weights(weights)
            return 1 + byte_len
        var comp_len = header
        var body = sub_bytes(input, 1, 1 + comp_len, "truncated FSE Huffman weights")
        var fse = FseTable()
        var used = fse.read_into(body, 12, MAX_FSE_WEIGHT_LOG)
        var fse_log = fse.accuracy_log
        var stream = sub_tail(body, used, "missing FSE weight stream")
        var br = RevBitReader(stream^)
        var s1 = br.read_bits(fse_log)
        var s2 = br.read_bits(fse_log)
        var nstates = len(fse.entries)
        var weights = List[Int]()
        while True:
            if s1 >= nstates:
                raise zerr("FSE weight state out of bounds")
            var e1 = fse.entries[s1]
            if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                raise zerr("too many Huffman weights")
            weights.append(e1.symbol)
            if br.remaining() < e1.nb_bits:
                if s2 >= nstates:
                    raise zerr("FSE weight state out of bounds")
                var e2 = fse.entries[s2]
                if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                    raise zerr("too many Huffman weights")
                weights.append(e2.symbol)
                break
            s1 = e1.baseline + br.read_bits(e1.nb_bits)

            if s2 >= nstates:
                raise zerr("FSE weight state out of bounds")
            var e2 = fse.entries[s2]
            if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                raise zerr("too many Huffman weights")
            weights.append(e2.symbol)
            if br.remaining() < e2.nb_bits:
                if s1 >= nstates:
                    raise zerr("FSE weight state out of bounds")
                var e1_last = fse.entries[s1]
                if len(weights) >= MAX_EXPLICIT_WEIGHTS:
                    raise zerr("too many Huffman weights")
                weights.append(e1_last.symbol)
                break
            s2 = e2.baseline + br.read_bits(e2.nb_bits)
        self.build_from_weights(weights)
        return 1 + comp_len

    def decode_into_range(
        self, mut br: RevBitReader, mut dst: List[UInt8], start: Int, end: Int
    ) raises:
        """Rust `decode_into_slice`: fills `dst[start..end]` with Huffman symbols from `br`."""
        var mb = self.max_bits
        if mb == 0:
            raise zerr("treeless literals without previous Huffman table")
        var want = end - start
        var decoded = 0
        while decoded < want and br.can_fast_refill():
            br.refill_fast()
            var entry = self.entries[br.peek_buffered(mb)]
            br.consume_buffered(entry & 0xFF)
            dst[start + decoded] = UInt8(entry >> 8)
            decoded += 1
        while not br.is_empty():
            if decoded >= want:
                raise zerr("Huffman stream exceeded regenerated size")
            var entry = self.entries[br.peek_padded(mb)]
            var nb = entry & 0xFF
            if nb == 0 or not br.consume(nb):
                raise zerr("invalid Huffman code")
            dst[start + decoded] = UInt8(entry >> 8)
            decoded += 1
        if decoded != want:
            raise zerr("Huffman stream size mismatch")

    def decode_stream(self, stream: List[UInt8], mut out: List[UInt8], expected: Int) raises:
        if self.max_bits == 0:
            raise zerr("treeless literals without previous Huffman table")
        var br = RevBitReader(sub_tail(stream, 0, "empty backwards bitstream"))
        var base = len(out)
        out.resize(base + expected, 0)
        self.decode_into_range(br, out, base, base + expected)

    def decode_four_streams(self, streams: List[UInt8], mut out: List[UInt8], regen: Int) raises:
        var mb = self.max_bits
        if mb == 0:
            raise zerr("treeless literals without previous Huffman table")
        if len(streams) < 6:
            raise zerr("truncated 4-stream jump table")
        var s1 = Int(streams[0]) | (Int(streams[1]) << 8)
        var s2 = Int(streams[2]) | (Int(streams[3]) << 8)
        var s3 = Int(streams[4]) | (Int(streams[5]) << 8)
        var p0 = 6
        var p1 = p0 + s1
        var p2 = p1 + s2
        var p3 = p2 + s3
        if p3 > len(streams):
            raise zerr("4-stream jump table out of bounds")
        var chunk = (regen + 3) // 4
        if regen < chunk * 3:
            raise zerr("invalid 4-stream literal length")
        var last = regen - chunk * 3
        var r0 = RevBitReader(sub_bytes(streams, p0, p1, "empty backwards bitstream"))
        var r1 = RevBitReader(sub_bytes(streams, p1, p2, "empty backwards bitstream"))
        var r2 = RevBitReader(sub_bytes(streams, p2, p3, "empty backwards bitstream"))
        var r3 = RevBitReader(sub_tail(streams, p3, "empty backwards bitstream"))
        var base = len(out)
        out.resize(base + regen, 0)
        var o0 = base
        var o1 = base + chunk
        var o2 = base + 2 * chunk
        var o3 = base + 3 * chunk
        var i = 0
        while i < last and r0.can_fast_refill() and r1.can_fast_refill() and r2.can_fast_refill() and r3.can_fast_refill():
            r0.refill_fast()
            r1.refill_fast()
            r2.refill_fast()
            r3.refill_fast()
            var e0 = self.entries[r0.peek_buffered(mb)]
            var e1 = self.entries[r1.peek_buffered(mb)]
            var e2 = self.entries[r2.peek_buffered(mb)]
            var e3 = self.entries[r3.peek_buffered(mb)]
            r0.consume_buffered(e0 & 0xFF)
            r1.consume_buffered(e1 & 0xFF)
            r2.consume_buffered(e2 & 0xFF)
            r3.consume_buffered(e3 & 0xFF)
            out[o0 + i] = UInt8(e0 >> 8)
            out[o1 + i] = UInt8(e1 >> 8)
            out[o2 + i] = UInt8(e2 >> 8)
            out[o3 + i] = UInt8(e3 >> 8)
            i += 1
        self.decode_into_range(r0, out, o0 + i, o0 + chunk)
        self.decode_into_range(r1, out, o1 + i, o1 + chunk)
        self.decode_into_range(r2, out, o2 + i, o2 + chunk)
        self.decode_into_range(r3, out, o3 + i, base + regen)


struct RevBitReader(Movable):
    """Rust `RevBitReader`: reads an RFC 8878 backwards bitstream (sentinel in the final byte)
    through an MSB-aligned 64-bit buffer. `byte_pos` is the exclusive upper index of unread bytes."""

    var data: List[UInt8]
    var byte_pos: Int
    var buf: UInt64
    var bits: Int

    def __init__(out self, var data: List[UInt8]) raises:
        if len(data) == 0:
            raise zerr("empty backwards bitstream")
        var last = Int(data[len(data) - 1])
        if last == 0:
            raise zerr("backwards bitstream missing sentinel bit")
        var sentinel = floor_log2(last)
        var buf: UInt64 = 0
        if sentinel != 0:
            buf = UInt64(last) << UInt64(64 - sentinel)
        self.byte_pos = len(data) - 1
        self.data = data^
        self.buf = buf
        self.bits = sentinel
        self.refill()

    def remaining(self) -> Int:
        return self.byte_pos * 8 + self.bits

    def is_empty(self) -> Bool:
        return self.byte_pos == 0 and self.bits == 0

    def can_fast_refill(self) -> Bool:
        return self.byte_pos >= 8

    def refill_fast(mut self):
        if self.bits <= 32:
            self.refill_8()

    def refill_8(mut self):
        var start = self.byte_pos - 8
        var raw: UInt64 = 0
        for k in range(8):
            raw |= UInt64(self.data[start + k]) << UInt64(8 * k)
        var take = (64 - self.bits) >> 3
        var added = take << 3
        var top = raw >> UInt64(64 - added)
        self.buf |= top << UInt64(64 - self.bits - added)
        self.byte_pos -= take
        self.bits += added

    def refill_slow(mut self):
        while self.bits <= 56 and self.byte_pos > 0:
            self.byte_pos -= 1
            self.bits += 8
            self.buf |= UInt64(self.data[self.byte_pos]) << UInt64(64 - self.bits)

    def refill(mut self):
        if self.bits <= 32:
            if self.byte_pos >= 8:
                self.refill_8()
            else:
                self.refill_slow()

    def read_bits(mut self, n: Int) raises -> Int:
        if n == 0:
            return 0
        if n > 32:
            raise zerr("bitstream underflow")
        if self.bits < n:
            self.refill()
            if self.bits < n:
                raise zerr("bitstream underflow")
        var val = Int(self.buf >> UInt64(64 - n))
        self.buf <<= UInt64(n)
        self.bits -= n
        return val

    def peek_buffered(self, n: Int) -> Int:
        return Int(self.buf >> UInt64(64 - n))

    def peek_padded(mut self, n: Int) -> Int:
        if self.bits < n:
            self.refill()
        return Int(self.buf >> UInt64(64 - n))

    def consume_buffered(mut self, n: Int):
        self.buf <<= UInt64(n)
        self.bits -= n

    def consume(mut self, n: Int) -> Bool:
        if n == 0:
            return True
        if n > 32:
            return False
        if n > self.bits:
            self.refill()
            if n > self.bits:
                return False
        self.buf <<= UInt64(n)
        self.bits -= n
        return True
