# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/fse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FSE (tANS) tables, RFC 8878 predefined distributions, sequence code tables and the reverse bitstream
reader/writer. Deviation: RevBitReader owns a copy of its bytes and always uses the byte-wise refill
(the 8-byte fast refills of the Rust code only change speed, not results)."""

comptime MAX_FSE_LOG: Int = 9
comptime MAX_FSE_SIZE: Int = 512
comptime PREDEF_LL_LOG: Int = 6
comptime PREDEF_OF_LOG: Int = 5
comptime PREDEF_ML_LOG: Int = 6
comptime MAX_LL_SYM: Int = 35
comptime MAX_OF_SYM: Int = 31
comptime MAX_ML_SYM: Int = 52
comptime MAX_LL_LOG: Int = 9
comptime MAX_OF_LOG: Int = 8
comptime MAX_ML_LOG: Int = 9


def predef_ll() -> List[Int]:
    return [4, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 2, 1, 1, 1, 1, 1, -1, -1, -1, -1]


def predef_of() -> List[Int]:
    return [1, 1, 1, 1, 1, 1, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1]


def predef_ml() -> List[Int]:
    return [
        1, 4, 3, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
        1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1,
    ]


def ll_base_list() -> List[Int]:
    return [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 40, 48, 64,
        128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536,
    ]


def ll_bits_list() -> List[Int]:
    return [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11,
        12, 13, 14, 15, 16,
    ]


def ml_base_list() -> List[Int]:
    return [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
        28, 29, 30, 31, 32, 33, 34, 35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027,
        2051, 4099, 8195, 16387, 32771, 65539,
    ]


def ml_bits_list() -> List[Int]:
    return [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
    ]


def ilog2(x: Int) -> Int:
    """Floor of log2 for x >= 1."""
    var r = 0
    var v = x
    while v > 1:
        v >>= 1
        r += 1
    return r


struct CodeTables(Copyable):
    """Baseline / extra-bit tables for literal-length and match-length codes."""

    var ll_base: List[Int]
    var ll_bits: List[Int]
    var ml_base: List[Int]
    var ml_bits: List[Int]

    def __init__(out self):
        self.ll_base = ll_base_list()
        self.ll_bits = ll_bits_list()
        self.ml_base = ml_base_list()
        self.ml_bits = ml_bits_list()


@fieldwise_init
struct CodeExtra(Copyable, ImplicitlyCopyable):
    var code: Int
    var extra: Int
    var bits: Int


def _code_and_extra(base: List[Int], bits: List[Int], v: Int) -> CodeExtra:
    # partition_point(|b| b <= v) - 1, saturating at 0 (bases are ascending).
    var lo = 0
    var hi = len(base)
    while lo < hi:
        var mid = (lo + hi) // 2
        if base[mid] <= v:
            lo = mid + 1
        else:
            hi = mid
    var code = lo - 1 if lo > 0 else 0
    return CodeExtra(code, v - base[code], bits[code])


def ll_code_and_extra(t: CodeTables, length: Int) -> CodeExtra:
    return _code_and_extra(t.ll_base, t.ll_bits, length)


def ml_code_and_extra(t: CodeTables, length: Int) -> CodeExtra:
    return _code_and_extra(t.ml_base, t.ml_bits, length)


def of_code_and_extra(of_val: Int) -> CodeExtra:
    var code = ilog2(of_val)
    return CodeExtra(code, of_val - (1 << code), code)


@fieldwise_init
struct FseEntry(Copyable, ImplicitlyCopyable):
    var symbol: Int
    var nb_bits: Int
    var baseline: Int


def spread_symbols(probs: List[Int], accuracy_log: Int, mut symbols: List[Int]) raises -> Int:
    """RFC 8878 4.1.2 symbol spread into `symbols` (len >= 1 << accuracy_log); returns table size."""
    if accuracy_log > MAX_FSE_LOG or len(probs) > 256:
        raise Error("InvalidFseTable")
    var size = 1 << accuracy_log
    var mask = size - 1
    var step = (size >> 1) + (size >> 3) + 3
    var high = size
    var total = 0
    for sym in range(len(probs)):
        var p = probs[sym]
        if p == -1:
            if high == 0:
                raise Error("InvalidFseTable")
            high -= 1
            symbols[high] = sym
            total += 1
        elif p > 0:
            total += p
        elif p < -1:
            raise Error("InvalidFseTable")
    if total != size:
        raise Error("InvalidFseTable")
    var pos = 0
    for sym in range(len(probs)):
        var p = probs[sym]
        if p <= 0:
            continue
        for _ in range(p):
            symbols[pos] = sym
            pos = (pos + step) & mask
            while pos >= high:
                pos = (pos + step) & mask
    if pos != 0:
        raise Error("InvalidFseTable")
    return size


def fill_from_probs(probs: List[Int], accuracy_log: Int) raises -> List[FseEntry]:
    var symbols = List[Int](length=MAX_FSE_SIZE, fill=0)
    var size = spread_symbols(probs, accuracy_log, symbols)
    var next_state = List[Int](length=256, fill=0)
    for sym in range(len(probs)):
        var p = probs[sym]
        if p == -1:
            next_state[sym] = 1
        elif p > 0:
            next_state[sym] = p
    var out = List[FseEntry]()
    for i in range(size):
        var sym = symbols[i]
        var state = next_state[sym]
        if state == 0:
            raise Error("InvalidFseTable")
        next_state[sym] = state + 1
        var high_bit = ilog2(state)
        var nb_bits = accuracy_log - high_bit if accuracy_log > high_bit else 0
        var baseline = (state << nb_bits) - size
        out.append(FseEntry(sym, nb_bits, baseline))
    return out^


def _peek(input: List[UInt8], bp: Int, n: Int) -> Int:
    if n == 0:
        return 0
    var byte = bp // 8
    var shift = bp % 8
    var v = 0
    var take = len(input) - byte
    if take < 0:
        take = 0
    if take > 4:
        take = 4
    for i in range(take):
        v |= Int(input[byte + i]) << (i * 8)
    return (v >> shift) & ((1 << n) - 1)


struct FseRead(Copyable):
    var accuracy_log: Int
    var consumed: Int
    var entries: List[FseEntry]

    def __init__(out self, accuracy_log: Int, consumed: Int, var entries: List[FseEntry]):
        self.accuracy_log = accuracy_log
        self.consumed = consumed
        self.entries = entries^


def fse_read(input: List[UInt8], max_symbol: Int, max_log: Int) raises -> FseRead:
    """RFC 8878 4.1.1 normalized-count header; returns the decoding table and bytes consumed."""
    var probs = List[Int](length=256, fill=0)
    var total_bits = len(input) * 8
    if total_bits < 4:
        raise Error("InvalidFseTable")
    var bit_pos = 0
    var accuracy_log = _peek(input, bit_pos, 4) + 5
    bit_pos += 4
    if accuracy_log > max_log or accuracy_log > MAX_FSE_LOG or max_symbol >= 256:
        raise Error("InvalidFseTable")
    var remaining = (1 << accuracy_log) + 1
    var threshold = 1 << accuracy_log
    var nb_bits = accuracy_log + 1
    var count = 0
    var prev_zero = False
    while remaining > 1 and count <= max_symbol:
        if prev_zero:
            while True:
                if bit_pos + 2 > total_bits:
                    raise Error("InvalidFseTable")
                var rep = _peek(input, bit_pos, 2)
                bit_pos += 2
                for _ in range(rep):
                    if count > max_symbol:
                        raise Error("InvalidFseTable")
                    probs[count] = 0
                    count += 1
                if rep < 3:
                    break
            if count > max_symbol:
                break
        var small = 2 * threshold - 1 - remaining
        var low = _peek(input, bit_pos, nb_bits - 1)
        var value: Int
        if low < small:
            bit_pos += nb_bits - 1
            value = low
        else:
            var full = _peek(input, bit_pos, nb_bits)
            bit_pos += nb_bits
            if full >= threshold:
                value = full - small
            else:
                value = full
        if bit_pos > total_bits:
            raise Error("InvalidFseTable")
        var prob = value - 1
        remaining -= 1 if prob == -1 else prob
        if remaining < 1:
            raise Error("InvalidFseTable")
        probs[count] = prob
        count += 1
        prev_zero = prob == 0
        while remaining < threshold and nb_bits > 1:
            nb_bits -= 1
            threshold >>= 1
    if remaining != 1:
        raise Error("InvalidFseTable")
    var consumed = (bit_pos + 7) // 8
    if consumed > len(input):
        raise Error("InvalidFseTable")
    var used = List[Int]()
    for i in range(count):
        used.append(probs[i])
    var entries = fill_from_probs(used, accuracy_log)
    return FseRead(accuracy_log, consumed, entries^)


def fse_from_probs(probs: List[Int], accuracy_log: Int) raises -> List[FseEntry]:
    if accuracy_log > MAX_FSE_LOG or len(probs) > 256:
        raise Error("InvalidFseTable")
    return fill_from_probs(probs, accuracy_log)


struct FseEncTable(Copyable):
    """Inverse of the decode table for O(1) tANS encoding."""

    var accuracy_log: Int
    var size: Int
    var cumul: List[Int]
    var norm: List[Int]
    var max_bits_out: List[Int]
    var min_state_plus: List[Int]
    var state_table: List[Int]

    def __init__(out self, probs: List[Int], accuracy_log: Int) raises:
        var symbols_buf = List[Int](length=MAX_FSE_SIZE, fill=0)
        var size = spread_symbols(probs, accuracy_log, symbols_buf)
        var n = len(probs)
        self.accuracy_log = accuracy_log
        self.size = size
        self.cumul = List[Int](length=n, fill=0)
        self.norm = List[Int](length=n, fill=0)
        self.max_bits_out = List[Int](length=n, fill=0)
        self.min_state_plus = List[Int](length=n, fill=0)
        var cursor = List[Int](length=n, fill=0)
        var cumul = 0
        for sym in range(n):
            var p = probs[sym]
            if p == 0:
                continue
            var nrm = 1 if p == -1 else p
            var high_bit = ilog2(nrm)
            var mbo = accuracy_log - high_bit
            self.cumul[sym] = cumul
            self.norm[sym] = nrm
            self.max_bits_out[sym] = mbo
            self.min_state_plus[sym] = nrm << mbo
            cursor[sym] = cumul
            cumul += nrm
        self.state_table = List[Int](length=size, fill=0)
        for table_idx in range(size):
            var s = symbols_buf[table_idx]
            self.state_table[cursor[s]] = table_idx
            cursor[s] += 1

    def init_state(self, sym: Int) -> Int:
        return self.state_table[self.cumul[sym]]


@fieldwise_init
struct EncStep(Copyable, ImplicitlyCopyable):
    var state: Int
    var bits: Int
    var nb_bits: Int


def fse_encode(t: FseEncTable, state: Int, sym: Int) -> EncStep:
    var shifted = state + t.size
    var nb_bits = t.max_bits_out[sym]
    if shifted < t.min_state_plus[sym]:
        nb_bits -= 1
    var u = shifted >> nb_bits
    var bits = shifted & ((1 << nb_bits) - 1)
    var prev = t.state_table[t.cumul[sym] + (u - t.norm[sym])]
    return EncStep(prev, bits, nb_bits)


struct PredefEncTables(Copyable):
    var ll: FseEncTable
    var of: FseEncTable
    var ml: FseEncTable

    def __init__(out self) raises:
        self.ll = FseEncTable(predef_ll(), PREDEF_LL_LOG)
        self.of = FseEncTable(predef_of(), PREDEF_OF_LOG)
        self.ml = FseEncTable(predef_ml(), PREDEF_ML_LOG)


struct RevBitReader(Copyable):
    """Backward bitstream reader (starts below the highest set sentinel bit of the last byte)."""

    var data: List[UInt8]
    var byte_pos: Int
    var buf: UInt64
    var bits_in_buf: Int
    var fast: Bool

    def __init__(out self, data: List[UInt8], fast: Bool = True) raises:
        if len(data) == 0:
            raise Error("MalformedBitstream")
        var last = Int(data[len(data) - 1])
        if last == 0:
            raise Error("MalformedBitstream")
        var sentinel = ilog2(last)
        self.data = data.copy()
        self.byte_pos = len(data) - 1
        self.bits_in_buf = sentinel
        self.fast = fast
        if sentinel == 0:
            self.buf = 0
        else:
            self.buf = UInt64(last) << UInt64(64 - sentinel)
        self.refill()

    def remaining(self) -> Int:
        return self.byte_pos * 8 + self.bits_in_buf

    def is_empty(self) -> Bool:
        return self.byte_pos == 0 and self.bits_in_buf == 0

    def can_fast_refill(self) -> Bool:
        return self.byte_pos >= 8

    def refill_8(mut self):
        """Loads up to 8 bytes below byte_pos in one word (requires byte_pos >= 8)."""
        var take = (64 - self.bits_in_buf) >> 3
        if take == 0:
            return
        var added = take << 3
        var w = self.data.unsafe_ptr().unsafe_offset(self.byte_pos - 8).unsafe_bitcast[UInt64]()
        var raw = w.unsafe_load[alignment=1]()
        self.buf |= (raw >> UInt64(64 - added)) << UInt64(64 - self.bits_in_buf - added)
        self.byte_pos -= take
        self.bits_in_buf += added

    def refill_fast(mut self):
        if self.bits_in_buf <= 32:
            self.refill_8()

    def refill_56(mut self):
        """Guarantees >= 57 buffered bits when can_fast_refill()."""
        if self.bits_in_buf <= 56:
            self.refill_8()

    def peek_buffered(self, n: Int) -> Int:
        if n == 0:
            return 0
        return Int(self.buf >> UInt64(64 - n))

    def consume_buffered(mut self, n: Int):
        self.buf <<= UInt64(n)
        self.bits_in_buf -= n

    def read_buffered(mut self, n: Int) -> Int:
        if n == 0:
            return 0
        var v = Int(self.buf >> UInt64(64 - n))
        self.buf <<= UInt64(n)
        self.bits_in_buf -= n
        return v

    def refill(mut self):
        if self.fast and self.bits_in_buf <= 32 and self.byte_pos >= 8:
            self.refill_8()
            return
        while self.bits_in_buf <= 56 and self.byte_pos > 0:
            self.byte_pos -= 1
            self.bits_in_buf += 8
            self.buf |= UInt64(self.data[self.byte_pos]) << UInt64(64 - self.bits_in_buf)

    def read_bits(mut self, n: Int) raises -> Int:
        if n == 0:
            return 0
        if n > 32:
            raise Error("MalformedBitstream")
        if self.bits_in_buf < n:
            self.refill()
            if self.bits_in_buf < n:
                raise Error("MalformedBitstream")
        var val = Int(self.buf >> UInt64(64 - n))
        self.buf <<= UInt64(n)
        self.bits_in_buf -= n
        return val

    def peek_padded(mut self, n: Int) -> Int:
        if n == 0:
            return 0
        if self.bits_in_buf < n:
            self.refill()
        return Int(self.buf >> UInt64(64 - n))

    def consume(mut self, n: Int) raises:
        if n == 0:
            return
        if n > 32:
            raise Error("MalformedBitstream")
        if n > self.bits_in_buf:
            self.refill()
            if n > self.bits_in_buf:
                raise Error("MalformedBitstream")
        self.buf <<= UInt64(n)
        self.bits_in_buf -= n


struct RevBitWriter(Copyable):
    """LSB-first bit appender; the output list is passed to each call."""

    var acc: UInt64
    var bits: Int

    def __init__(out self):
        self.acc = 0
        self.bits = 0

    def write_bits(mut self, mut out: List[UInt8], value: Int, n: Int):
        if n == 0:
            return
        var mask = (UInt64(1) << UInt64(n)) - 1
        self.acc |= (UInt64(value) & mask) << UInt64(self.bits)
        self.bits += n
        while self.bits >= 8:
            out.append(UInt8(self.acc & 0xFF))
            self.acc >>= 8
            self.bits -= 8

    def finish(mut self, mut out: List[UInt8]):
        self.write_bits(out, 1, 1)
        if self.bits > 0:
            out.append(UInt8(self.acc & 0xFF))
