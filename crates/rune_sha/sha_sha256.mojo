# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-sha/src/sha256.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""FIPS 180-4 SHA-256 incremental and one-shot hashing.

Only the portable scalar compression is ported; the x86 SHA-NI and aarch64 SHA2 kernels
are not (results are identical). Redacted Debug is repr()."""

from rune_sha.sha_ct import wipe_bytes

comptime BLOCK_BYTES = 64
comptime DIGEST_BYTES = 32
comptime PAD_THRESHOLD = BLOCK_BYTES - 8

def h0_init() -> List[UInt32]:
    return [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]

def k_table() -> List[UInt32]:
    return [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2
    ]


@always_inline
def rotr(x: UInt32, n: Int) -> UInt32:
    return (x >> UInt32(n)) | (x << UInt32(32 - n))


struct Sha256(Copyable, Writable, Defaultable):
    var state: List[UInt32]
    var block: List[UInt8]
    var block_len: Int
    var bit_len: UInt64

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
        for i in range(8):
            self.block[PAD_THRESHOLD + i] = UInt8((self.bit_len >> UInt64(8 * (7 - i))) & 0xFF)
        compress_blocks(self.state, self.block, 0, 1)
        var out = List[UInt8](length=DIGEST_BYTES, fill=0)
        for w in range(8):
            for k in range(4):
                out[w * 4 + k] = UInt8((self.state[w] >> UInt32(8 * (3 - k))) & 0xFF)
        self.reset()
        return out^

    def reset(mut self):
        wipe_bytes(self.block)
        self.state = h0_init()
        self.block_len = 0
        self.bit_len = 0

    @staticmethod
    def digest(data: Span[mut=False, UInt8, _]) -> List[UInt8]:
        return sha256(data)

    def update_slice(mut self, data: Span[mut=False, UInt8, _]):
        var n = len(data)
        if n == 0:
            return
        self.bit_len = self.bit_len + UInt64(n) * 8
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
        writer.write("Sha256 { .. }")

    def write_repr_to(self, mut writer: Some[Writer]):
        writer.write("Sha256 { .. }")


def sha256(data: Span[mut=False, UInt8, _]) -> List[UInt8]:
    var hasher = Sha256()
    hasher.update_slice(data)
    return hasher^.finalize()


def compress_blocks(mut state: List[UInt32], data: Span[mut=False, UInt8, _], start: Int, blocks: Int):
    """compress_blocks_scalar over `blocks` 64-byte blocks of `data` starting at `start`."""
    var w = List[UInt32](length=64, fill=0)
    var kk = k_table()
    for bi in range(blocks):
        var base = start + bi * BLOCK_BYTES
        for i in range(16):
            var o = base + i * 4
            w[i] = (UInt32(data[o]) << 24) | (UInt32(data[o + 1]) << 16) | (UInt32(data[o + 2]) << 8) | UInt32(data[o + 3])
        for i in range(16, 64):
            var s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            var s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] + s0 + w[i - 7] + s1
        var a = state[0]
        var b = state[1]
        var c = state[2]
        var d = state[3]
        var e = state[4]
        var f = state[5]
        var g = state[6]
        var h = state[7]
        for i in range(64):
            var s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            var ch = (e & f) ^ (~e & g)
            var t1 = h + s1 + ch + kk[i] + w[i]
            var s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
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
