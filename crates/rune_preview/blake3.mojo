# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/blake3.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Self-contained BLAKE3 hasher (256-bit digests) for rune-preview.

Scalar port of the upstream hasher: chunk state, parent-node CV stack, hex output.
Wrapping u32 adds use plain `+` (SHA port convention); no `&+` operators in Mojo 1.3."""

comptime BLOCK_LEN = 64
comptime CHUNK_LEN = 1024
comptime CHUNK_START: UInt32 = 1
comptime CHUNK_END: UInt32 = 2
comptime PARENT: UInt32 = 4
comptime ROOT: UInt32 = 8


def iv() -> List[UInt32]:
    return [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]


def msg_schedule() -> List[Int]:
    # 7 rounds x 16 message indices, flattened.
    return [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8,
        3, 4, 10, 12, 13, 2, 7, 14, 6, 5, 9, 0, 11, 15, 8, 1,
        10, 7, 12, 9, 14, 3, 13, 15, 4, 0, 11, 2, 5, 8, 1, 6,
        12, 13, 9, 11, 15, 10, 14, 8, 7, 2, 5, 3, 0, 1, 6, 4,
        9, 14, 11, 5, 8, 12, 15, 1, 13, 3, 0, 10, 2, 6, 4, 7,
        11, 15, 5, 0, 1, 9, 8, 6, 14, 10, 2, 12, 3, 4, 7, 13]


def rotr(x: UInt32, n: Int) -> UInt32:
    return (x >> UInt32(n)) | (x << UInt32(32 - n))


def g(mut s: List[UInt32], a: Int, b: Int, c: Int, d: Int, mx: UInt32, my: UInt32):
    s[a] = s[a] + s[b] + mx
    s[d] = rotr(s[d] ^ s[a], 16)
    s[c] = s[c] + s[d]
    s[b] = rotr(s[b] ^ s[c], 12)
    s[a] = s[a] + s[b] + my
    s[d] = rotr(s[d] ^ s[a], 8)
    s[c] = s[c] + s[d]
    s[b] = rotr(s[b] ^ s[c], 7)


def compress(
    cv: List[UInt32], words: List[UInt32], counter: UInt64, block_len: UInt32, flags: UInt32
) -> List[UInt32]:
    var ms = msg_schedule()
    var k = iv()
    var s = List[UInt32](length=16, fill=0)
    for i in range(8):
        s[i] = cv[i]
        s[8 + i] = k[i]
    s[12] = UInt32(counter & 0xFFFFFFFF)
    s[13] = UInt32(counter >> 32)
    s[14] = block_len
    s[15] = flags
    for r in range(7):
        var o = r * 16
        g(s, 0, 4, 8, 12, words[ms[o]], words[ms[o + 1]])
        g(s, 1, 5, 9, 13, words[ms[o + 2]], words[ms[o + 3]])
        g(s, 2, 6, 10, 14, words[ms[o + 4]], words[ms[o + 5]])
        g(s, 3, 7, 11, 15, words[ms[o + 6]], words[ms[o + 7]])
        g(s, 0, 5, 10, 15, words[ms[o + 8]], words[ms[o + 9]])
        g(s, 1, 6, 11, 12, words[ms[o + 10]], words[ms[o + 11]])
        g(s, 2, 7, 8, 13, words[ms[o + 12]], words[ms[o + 13]])
        g(s, 3, 4, 9, 14, words[ms[o + 14]], words[ms[o + 15]])
    var out = List[UInt32](length=8, fill=0)
    for i in range(8):
        out[i] = s[i] ^ s[i + 8]
    return out^


def words_from_block(block: List[UInt8]) -> List[UInt32]:
    var words = List[UInt32](length=16, fill=0)
    for i in range(16):
        var off = i * 4
        words[i] = (
            UInt32(block[off])
            | (UInt32(block[off + 1]) << 8)
            | (UInt32(block[off + 2]) << 16)
            | (UInt32(block[off + 3]) << 24)
        )
    return words^


def parent_cv(left: List[UInt32], right: List[UInt32], is_root: Bool) -> List[UInt32]:
    var words = List[UInt32](length=16, fill=0)
    for i in range(8):
        words[i] = left[i]
        words[8 + i] = right[i]
    var flags = PARENT
    if is_root:
        flags = flags | ROOT
    return compress(iv(), words, 0, UInt32(BLOCK_LEN), flags)


def words_to_hex(words: List[UInt32]) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var s = String()
    for w in range(8):
        for k in range(4):
            var byte = (words[w] >> UInt32(8 * k)) & 0xFF
            s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte >> 4)])))
            s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(byte & 15)])))
    return s


struct ChunkState(Movable):
    var cv: List[UInt32]
    var chunk_counter: UInt64
    var buf: List[UInt8]
    var buf_len: Int
    var blocks_compressed: Int

    def __init__(out self, chunk_counter: UInt64):
        self.cv = iv()
        self.chunk_counter = chunk_counter
        self.buf = List[UInt8](length=BLOCK_LEN, fill=0)
        self.buf_len = 0
        self.blocks_compressed = 0

    def len(self) -> Int:
        return BLOCK_LEN * self.blocks_compressed + self.buf_len

    def update(mut self, data: Span[mut=False, UInt8, _]):
        var pos = 0
        var n = len(data)
        while pos < n:
            if self.buf_len == BLOCK_LEN:
                var words = words_from_block(self.buf)
                var flags = CHUNK_START if self.blocks_compressed == 0 else UInt32(0)
                self.cv = compress(self.cv, words, self.chunk_counter, UInt32(BLOCK_LEN), flags)
                self.blocks_compressed += 1
                self.buf = List[UInt8](length=BLOCK_LEN, fill=0)
                self.buf_len = 0
            var take = min(BLOCK_LEN - self.buf_len, n - pos)
            for i in range(take):
                self.buf[self.buf_len + i] = data[pos + i]
            self.buf_len += take
            pos += take

    def output(self, is_root: Bool) -> List[UInt32]:
        var block = List[UInt8](length=BLOCK_LEN, fill=0)
        for i in range(self.buf_len):
            block[i] = self.buf[i]
        var flags = CHUNK_END
        if self.blocks_compressed == 0:
            flags = flags | CHUNK_START
        if is_root:
            flags = flags | ROOT
        return compress(
            self.cv, words_from_block(block), self.chunk_counter, UInt32(self.buf_len), flags)


struct Hasher(Movable):
    var chunk_state: ChunkState
    var cv_stack: List[List[UInt32]]

    def __init__(out self):
        self.chunk_state = ChunkState(0)
        self.cv_stack = List[List[UInt32]]()

    def add_chunk_cv(mut self, var new_cv: List[UInt32], var total_chunks: UInt64):
        while (total_chunks & 1) == 0:
            var left = self.cv_stack.pop()
            new_cv = parent_cv(left, new_cv, False)
            total_chunks >>= 1
        self.cv_stack.append(new_cv^)

    def update(mut self, data: Span[mut=False, UInt8, _]):
        var pos = 0
        var n = len(data)
        while pos < n:
            if self.chunk_state.len() == CHUNK_LEN:
                var cv = self.chunk_state.output(False)
                var total = self.chunk_state.chunk_counter + 1
                self.add_chunk_cv(cv^, total)
                self.chunk_state = ChunkState(total)
            var take = min(CHUNK_LEN - self.chunk_state.len(), n - pos)
            self.chunk_state.update(data[pos : pos + take])
            pos += take

    def finalize_hex(self) -> String:
        if len(self.cv_stack) == 0:
            return words_to_hex(self.chunk_state.output(True))
        var cv = self.chunk_state.output(False)
        var remaining = len(self.cv_stack)
        while remaining > 0:
            remaining -= 1
            cv = parent_cv(self.cv_stack[remaining], cv, remaining == 0)
        return words_to_hex(cv)


def hash_hex(data: Span[mut=False, UInt8, _]) -> String:
    var h = Hasher()
    h.update(data)
    return h.finalize_hex()
