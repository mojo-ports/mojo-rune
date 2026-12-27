# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-sha/src/sha512.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FIPS 180-4 SHA-512 incremental and one-shot hashing.

Redacted Debug is repr(). bit_len is a UInt128 counter."""

from rune_sha.sha_ct import wipe_bytes

comptime BLOCK_BYTES = 128
comptime DIGEST_BYTES = 64
comptime PAD_THRESHOLD = BLOCK_BYTES - 16

def h0_init() -> List[UInt64]:
    return [
        0x6A09E667F3BCC908, 0xBB67AE8584CAA73B, 0x3C6EF372FE94F82B, 0xA54FF53A5F1D36F1,
        0x510E527FADE682D1, 0x9B05688C2B3E6C1F, 0x1F83D9ABFB41BD6B, 0x5BE0CD19137E2179]

def k_table() -> List[UInt64]:
    return [
        0x428A2F98D728AE22, 0x7137449123EF65CD, 0xB5C0FBCFEC4D3B2F, 0xE9B5DBA58189DBBC,
        0x3956C25BF348B538, 0x59F111F1B605D019, 0x923F82A4AF194F9B, 0xAB1C5ED5DA6D8118,
        0xD807AA98A3030242, 0x12835B0145706FBE, 0x243185BE4EE4B28C, 0x550C7DC3D5FFB4E2,
        0x72BE5D74F27B896F, 0x80DEB1FE3B1696B1, 0x9BDC06A725C71235, 0xC19BF174CF692694,
        0xE49B69C19EF14AD2, 0xEFBE4786384F25E3, 0x0FC19DC68B8CD5B5, 0x240CA1CC77AC9C65,
        0x2DE92C6F592B0275, 0x4A7484AA6EA6E483, 0x5CB0A9DCBD41FBD4, 0x76F988DA831153B5,
        0x983E5152EE66DFAB, 0xA831C66D2DB43210, 0xB00327C898FB213F, 0xBF597FC7BEEF0EE4,
        0xC6E00BF33DA88FC2, 0xD5A79147930AA725, 0x06CA6351E003826F, 0x142929670A0E6E70,
        0x27B70A8546D22FFC, 0x2E1B21385C26C926, 0x4D2C6DFC5AC42AED, 0x53380D139D95B3DF,
        0x650A73548BAF63DE, 0x766A0ABB3C77B2A8, 0x81C2C92E47EDAEE6, 0x92722C851482353B,
        0xA2BFE8A14CF10364, 0xA81A664BBC423001, 0xC24B8B70D0F89791, 0xC76C51A30654BE30,
        0xD192E819D6EF5218, 0xD69906245565A910, 0xF40E35855771202A, 0x106AA07032BBD1B8,
        0x19A4C116B8D2D0C8, 0x1E376C085141AB53, 0x2748774CDF8EEB99, 0x34B0BCB5E19B48A8,
        0x391C0CB3C5C95A63, 0x4ED8AA4AE3418ACB, 0x5B9CCA4F7763E373, 0x682E6FF3D6B2B8A3,
        0x748F82EE5DEFB2FC, 0x78A5636F43172F60, 0x84C87814A1F0AB72, 0x8CC702081A6439EC,
        0x90BEFFFA23631E28, 0xA4506CEBDE82BDE9, 0xBEF9A3F7B2C67915, 0xC67178F2E372532B,
        0xCA273ECEEA26619C, 0xD186B8C721C0C207, 0xEADA7DD6CDE0EB1E, 0xF57D4F7FEE6ED178,
        0x06F067AA72176FBA, 0x0A637DC5A2C898A6, 0x113F9804BEF90DAE, 0x1B710B35131C471B,
        0x28DB77F523047D84, 0x32CAAB7B40C72493, 0x3C9EBE0A15C9BEBC, 0x431D67C49C100D4C,
        0x4CC5D4BECB3E42B6, 0x597F299CFC657E2A, 0x5FCB6FAB3AD6FAEC, 0x6C44198C4A475817
    ]


@always_inline
def rotr(x: UInt64, n: Int) -> UInt64:
    return (x >> UInt64(n)) | (x << UInt64(64 - n))


struct Sha512(Copyable, Writable, Defaultable):
    var state: List[UInt64]
    var block: List[UInt8]
    var block_len: Int
    var bit_len: UInt128

    comptime BLOCK_LEN = BLOCK_BYTES
    comptime DIGEST_LEN = DIGEST_BYTES

    def __init__(out self):
        self.state = h0_init()
        self.block = List[UInt8](length=BLOCK_BYTES, fill=0)
        self.block_len = 0
        self.bit_len = 0

    def update(mut self, data: Span[mut=False, UInt8, _]):
        self.update_slice(data)

    def chain_update(var self, data: Span[mut=False, UInt8, _]) -> Self:
        self.update_slice(data)
        return self^

    def finalize(var self) -> List[UInt8]:
        return self.finalize_reset()

    def finalize_reset(mut self) -> List[UInt8]:
        self.block[self.block_len] = 0x80
        self.block_len += 1
        if self.block_len > PAD_THRESHOLD:
            for i in range(self.block_len, BLOCK_BYTES):
                self.block[i] = 0
            compress_blocks(self.state, self.block, 0, 1)
            self.block_len = 0
        for i in range(self.block_len, PAD_THRESHOLD):
            self.block[i] = 0
        for i in range(16):
            self.block[PAD_THRESHOLD + i] = (self.bit_len >> UInt128(8 * (15 - i))).cast[DType.uint8]()
        compress_blocks(self.state, self.block, 0, 1)
        var out = List[UInt8](length=DIGEST_BYTES, fill=0)
        for w in range(8):
            for k in range(8):
                out[w * 8 + k] = UInt8((self.state[w] >> UInt64(8 * (7 - k))) & 0xFF)
        self.reset()
        return out^

    def reset(mut self):
        wipe_bytes(self.block)
        self.state = h0_init()
        self.block_len = 0
        self.bit_len = 0

    @staticmethod
    def digest(data: Span[mut=False, UInt8, _]) -> List[UInt8]:
        return sha512(data)

    def update_slice(mut self, data: Span[mut=False, UInt8, _]):
        var n = len(data)
        if n == 0:
            return
        self.bit_len = self.bit_len + UInt128(n) * 8
        var pos = 0
        if self.block_len > 0:
            var take = min(BLOCK_BYTES - self.block_len, n)
            for i in range(take):
                self.block[self.block_len + i] = data[i]
            self.block_len += take
            pos = take
            if self.block_len == BLOCK_BYTES:
                compress_blocks(self.state, self.block, 0, 1)
                self.block_len = 0
        var remaining = n - pos
        var full_blocks = remaining // BLOCK_BYTES
        if full_blocks > 0:
            compress_blocks(self.state, data, pos, full_blocks)
            pos += full_blocks * BLOCK_BYTES
        var rem = n - pos
        if rem > 0:
            for i in range(rem):
                self.block[i] = data[pos + i]
            self.block_len = rem

    def write_to(self, mut writer: Some[Writer]):
        writer.write("Sha512 { .. }")

    def write_repr_to(self, mut writer: Some[Writer]):
        writer.write("Sha512 { .. }")


def sha512(data: Span[mut=False, UInt8, _]) -> List[UInt8]:
    var hasher = Sha512()
    hasher.update_slice(data)
    return hasher^.finalize()


def compress_blocks(mut state: List[UInt64], data: Span[mut=False, UInt8, _], start: Int, blocks: Int):
    """compress_blocks_scalar over `blocks` 128-byte blocks of `data` starting at `start`."""
    var w = List[UInt64](length=80, fill=0)
    var kk = k_table()
    for bi in range(blocks):
        var base = start + bi * BLOCK_BYTES
        for i in range(16):
            var o = base + i * 8
            var v: UInt64 = 0
            for k in range(8):
                v = (v << 8) | UInt64(data[o + k])
            w[i] = v
        for i in range(16, 80):
            var s0 = rotr(w[i - 15], 1) ^ rotr(w[i - 15], 8) ^ (w[i - 15] >> 7)
            var s1 = rotr(w[i - 2], 19) ^ rotr(w[i - 2], 61) ^ (w[i - 2] >> 6)
            w[i] = w[i - 16] + s0 + w[i - 7] + s1
        var a = state[0]
        var b = state[1]
        var c = state[2]
        var d = state[3]
        var e = state[4]
        var f = state[5]
        var g = state[6]
        var h = state[7]
        for i in range(80):
            var s1 = rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41)
            var ch = (e & f) ^ (~e & g)
            var t1 = h + s1 + ch + kk[i] + w[i]
            var s0 = rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39)
            var maj = (a & b) ^ (a & c) ^ (b & c)
            var t2 = s0 + maj
            h = g
            g = f
            f = e
            e = d + t1
            d = c
            c = b
            b = a
            a = t1 + t2
        state[0] += a
        state[1] += b
        state[2] += c
        state[3] += d
        state[4] += e
        state[5] += f
        state[6] += g
        state[7] += h
