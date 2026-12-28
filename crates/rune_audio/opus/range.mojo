# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/range.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Opus (RFC 6716 section 4.1) range decoder with the raw-bit window from the end of the buffer.

State is `UInt32` where upstream uses `u32`, so wrapping arithmetic matches. `shrink_storage` keeps
a logical length `buf_len`; bytes past the end read as zero, as in upstream.

Deviations from upstream `opus/range.rs`:
- The decoder keeps a copy of the packet bytes (`buf`) rather than a borrowed slice.
- `storage()` and `shrink_storage` operate on `buf_len`.
"""

comptime EC_SYM_BITS: Int = 8
comptime EC_SYM_MAX: UInt32 = 255
comptime EC_CODE_BITS: Int = 32
comptime EC_CODE_SHIFT: Int = 23
comptime EC_CODE_TOP: UInt32 = 0x8000_0000
comptime EC_CODE_BOT: UInt32 = 0x0080_0000
comptime EC_CODE_EXTRA: Int = 7
comptime EC_UINT_BITS: Int = 8
comptime EC_WINDOW_SIZE: Int = 32
comptime EC_MAX_RAW_BITS: Int = 25
comptime BITRES: Int = 3
comptime LAPLACE_LOG_MINP: Int = 0
comptime LAPLACE_MINP: Int = 1
comptime LAPLACE_NMIN: Int = 16
comptime LAPLACE_TOTAL: Int = 32768
comptime LAPLACE_MAX_FS0: Int = 32768 - 1 * (2 * 16)
comptime LAPLACE_MAX_DECAY: Int = 11456
comptime LAPLACE_DECAY_SCALE: Int = 16384
comptime INIT_BITS: Int = 32 + 1 - ((32 - 7) // 8) * 8


def ilog32(x: UInt32) -> Int:
    """`u32::BITS - x.leading_zeros()`: the position of the highest set bit (0 for zero)."""
    var n = 0
    var v = x
    while v != 0:
        n += 1
        v >>= 1
    return n


struct RangeDecoder(Copyable):
    var buf: List[UInt8]
    var buf_len: Int
    var end_offs: Int
    var end_window: UInt32
    var nend_bits: Int
    var nbits_total: Int
    var offs: Int
    var rng: UInt32
    var val: UInt32
    var ext: UInt32
    var rem: UInt32
    var error: Bool

    def __init__(out self, var buf: List[UInt8]):
        self.buf_len = len(buf)
        self.buf = buf^
        self.end_offs = 0
        self.end_window = 0
        self.nend_bits = 0
        self.nbits_total = INIT_BITS
        self.offs = 0
        self.rng = UInt32(1) << UInt32(EC_CODE_EXTRA)
        self.val = 0
        self.ext = 0
        self.rem = 0
        self.error = False
        self.rem = self.read_byte()
        self.val = self.rng - 1 - (self.rem >> UInt32(EC_SYM_BITS - EC_CODE_EXTRA))
        self.normalize()

    def storage(self) -> Int:
        return self.buf_len

    def range_value(self) -> UInt32:
        return self.rng

    def val_value(self) -> UInt32:
        return self.val

    def has_error(self) -> Bool:
        return self.error

    def shrink_storage(mut self, nbytes: Int):
        var new_len = self.buf_len - nbytes
        if new_len < 0:
            new_len = 0
        self.buf_len = new_len
        if self.offs > new_len:
            self.offs = new_len

    def tell(self) -> Int:
        return self.nbits_total - ilog32(self.rng)

    def tell_frac(self) -> Int:
        var nbits = UInt32(self.nbits_total) << UInt32(BITRES)
        var l = UInt32(ilog32(self.rng))
        if l < 16:
            return Int(nbits - (l << UInt32(BITRES)))
        var r = self.rng >> (l - 16)
        var i = 0
        while i < BITRES:
            r = (r * r) >> 15
            var bit = r >> 16
            l = (l << 1) | bit
            r >>= bit
            i += 1
        return Int(nbits - l)

    def decode(mut self, ft: UInt32) -> UInt32:
        if ft == 0:
            self.ext = 1
            self.error = True
            return 0
        self.ext = self.rng // ft
        if self.ext == 0:
            self.ext = 1
            self.error = True
        var q = self.val // self.ext
        var sat = q + 1 if q < 0xFFFF_FFFF else 0xFFFF_FFFF
        var m = sat if sat < ft else ft
        return ft - m

    def decode_bin(mut self, bits: Int) -> UInt32:
        if bits == 0:
            self.ext = self.rng if self.rng > 1 else 1
            return 0
        if bits >= 32:
            self.ext = 1
            self.error = True
            return 0
        self.ext = self.rng >> UInt32(bits)
        if self.ext == 0:
            self.ext = 1
            self.error = True
        var ft = UInt32(1) << UInt32(bits)
        var q = self.val // self.ext
        var sat = q + 1 if q < 0xFFFF_FFFF else 0xFFFF_FFFF
        var m = sat if sat < ft else ft
        return ft - m

    def update(mut self, fl: UInt32, fh: UInt32, ft: UInt32):
        var s = self.ext * (ft - fh)
        self.val = self.val - s
        if fl > 0:
            self.rng = self.ext * (fh - fl)
        else:
            self.rng = self.rng - s
        self.normalize()

    def dec_bit_logp(mut self, logp: Int) -> Int:
        if logp == 0 or logp >= 32:
            self.error = True
            return 0
        var r = self.rng
        var d = self.val
        var s = r >> UInt32(logp)
        var ret = d < s
        if not ret:
            self.val = d - s
        var next_rng: UInt32
        if ret:
            next_rng = s
        else:
            next_rng = r - s
        if next_rng == 0:
            self.rng = 1
            self.error = True
        else:
            self.rng = next_rng
        self.normalize()
        return 1 if ret else 0

    def dec_icdf(mut self, icdf: List[UInt8], ftb: Int) -> Int:
        return self.dec_icdf_span(icdf, 0, len(icdf), ftb)

    def dec_icdf_span(mut self, icdf: List[UInt8], start: Int, end: Int, ftb: Int) -> Int:
        """`dec_icdf` over the slice `icdf[start:end]` (Rust sub-slices of a larger table)."""
        var n = end - start
        if n <= 0 or ftb >= 32:
            self.error = True
            return 0
        var s = self.rng
        var d = self.val
        var r = s >> UInt32(ftb)
        var t = s
        var ret = 0
        for i in range(n):
            t = s
            s = r * UInt32(icdf[start + i])
            ret = i
            if d >= s:
                break
        if t <= s:
            self.val = 0
            self.rng = self.rng if self.rng > 1 else 1
            self.error = True
            self.normalize()
            return ret
        self.val = d - s
        self.rng = t - s
        self.normalize()
        return ret

    def dec_uint(mut self, ft: UInt32) -> UInt32:
        if ft <= 1:
            return 0
        var ft_m1 = ft - 1
        var ftb = ilog32(ft_m1)
        if ftb > EC_UINT_BITS:
            var raw_bits = ftb - EC_UINT_BITS
            var top = (ft_m1 >> UInt32(raw_bits)) + 1
            var s = self.decode(top)
            self.update(s, s + 1, top)
            var t = (s << UInt32(raw_bits)) | self.dec_bits(raw_bits)
            if t <= ft_m1:
                return t
            self.error = True
            return ft_m1
        var s2 = self.decode(ft)
        self.update(s2, s2 + 1, ft)
        return s2

    def dec_bits(mut self, bits: Int) -> UInt32:
        if bits == 0:
            return 0
        if bits <= EC_MAX_RAW_BITS:
            return self.dec_bits_chunk(bits)
        var b = bits if bits < 32 else 32
        var lo = self.dec_bits_chunk(EC_MAX_RAW_BITS)
        return lo | (self.dec_bits_chunk(b - EC_MAX_RAW_BITS) << UInt32(EC_MAX_RAW_BITS))

    def dec_laplace(mut self, fs_in: Int, decay: Int) -> Int:
        var fs = fs_in
        var fm = Int(self.decode_bin(15))
        var val = 0
        var fl = 0
        if fm >= fs:
            val += 1
            fl = fs
            var a = LAPLACE_MAX_FS0 - fs
            if a < 0:
                a = 0
            var b = LAPLACE_DECAY_SCALE - decay
            if b < 0:
                b = 0
            fs = ((a * b) >> 15) + LAPLACE_MINP
            while fs > LAPLACE_MINP and fm >= fl + 2 * fs:
                fs *= 2
                fl += fs
                fs = (((fs - 2 * LAPLACE_MINP) * decay) >> 15) + LAPLACE_MINP
                val += 1
            if fs <= LAPLACE_MINP:
                var di = (fm - fl) >> (LAPLACE_LOG_MINP + 1)
                val += di
                fl += 2 * di * LAPLACE_MINP
            if fm < fl + fs:
                val = -val
            else:
                fl += fs
        var fh = fl + fs
        if fh > LAPLACE_TOTAL:
            fh = LAPLACE_TOTAL
        self.update(UInt32(fl), UInt32(fh), UInt32(LAPLACE_TOTAL))
        return val

    def dec_bits_chunk(mut self, bits: Int) -> UInt32:
        var window = self.end_window
        var available = self.nend_bits
        if available < bits:
            while True:
                window |= self.read_byte_from_end() << UInt32(available)
                available += EC_SYM_BITS
                if available > EC_WINDOW_SIZE - EC_SYM_BITS:
                    break
        var ret = window & ((UInt32(1) << UInt32(bits)) - 1)
        self.end_window = window >> UInt32(bits)
        self.nend_bits = available - bits
        self.nbits_total += bits
        return ret

    def normalize(mut self):
        while self.rng > 0 and self.rng <= EC_CODE_BOT:
            self.nbits_total += EC_SYM_BITS
            self.rng = self.rng << UInt32(EC_SYM_BITS)
            var sym = self.rem
            self.rem = self.read_byte()
            sym = ((sym << UInt32(EC_SYM_BITS)) | self.rem) >> UInt32(EC_SYM_BITS - EC_CODE_EXTRA)
            self.val = ((self.val << UInt32(EC_SYM_BITS)) + (EC_SYM_MAX & ~sym)) & (EC_CODE_TOP - 1)

    def read_byte(mut self) -> UInt32:
        var b: UInt32 = 0
        if self.offs < self.buf_len:
            b = UInt32(self.buf[self.offs])
        self.offs = self.offs + 1
        if self.offs > self.buf_len:
            self.offs = self.buf_len
        return b

    def read_byte_from_end(mut self) -> UInt32:
        if self.end_offs >= self.buf_len:
            return 0
        self.end_offs += 1
        return UInt32(self.buf[self.buf_len - self.end_offs])
