# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/blake3.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""BLAKE3 256-bit hash (default mode), byte-for-byte with the spec.

Single-threaded: upstream's 4-chunk SIMD batches and scoped-thread stripes (blake3/parallel.rs)
only change how chunks are scheduled, so this port hashes every chunk serially and gets the
same digest. Words are 32-bit with plain `+`, which wraps in Mojo 1.3 (no `&+` operators).
"""

comptime OUT_LEN = 32
comptime _BLOCK_LEN = 64
comptime _CHUNK_LEN = 1024
comptime _CHUNK_START: UInt32 = 1 << 0
comptime _CHUNK_END: UInt32 = 1 << 1
comptime _PARENT: UInt32 = 1 << 2
comptime _ROOT: UInt32 = 1 << 3
comptime _HEX = "0123456789abcdef"


def _iv() -> List[UInt32]:
    return [
        0x6A09_E667, 0xBB67_AE85, 0x3C6E_F372, 0xA54F_F53A,
        0x510E_527F, 0x9B05_688C, 0x1F83_D9AB, 0x5BE0_CD19,
    ]


def _schedule() -> List[Int]:
    """MSG_SCHEDULE flattened: entry r*16+i is the message word for round r, slot i."""
    return [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8,
        3, 4, 10, 12, 13, 2, 7, 14, 6, 5, 9, 0, 11, 15, 8, 1,
        10, 7, 12, 9, 14, 3, 13, 15, 4, 0, 11, 2, 5, 8, 1, 6,
        12, 13, 9, 11, 15, 10, 14, 8, 7, 2, 5, 3, 0, 1, 6, 4,
        9, 14, 11, 5, 8, 12, 15, 1, 13, 3, 0, 10, 2, 6, 4, 7,
        11, 15, 5, 0, 1, 9, 8, 6, 14, 10, 2, 12, 3, 4, 7, 13,
    ]


def _rotr(x: UInt32, n: UInt32) -> UInt32:
    return (x >> n) | (x << (32 - n))


def _g(mut s: List[UInt32], a: Int, b: Int, c: Int, d: Int, mx: UInt32, my: UInt32):
    s[a] = s[a] + s[b] + mx
    s[d] = _rotr(s[d] ^ s[a], 16)
    s[c] = s[c] + s[d]
    s[b] = _rotr(s[b] ^ s[c], 12)
    s[a] = s[a] + s[b] + my
    s[d] = _rotr(s[d] ^ s[a], 8)
    s[c] = s[c] + s[d]
    s[b] = _rotr(s[b] ^ s[c], 7)


def _compress(
    cv: List[UInt32], words: List[UInt32], counter: UInt64, block_len: UInt32, flags: UInt32
) -> List[UInt32]:
    var iv = _iv()
    var s = List[UInt32]()
    for i in range(8):
        s.append(cv[i])
    for i in range(4):
        s.append(iv[i])
    s.append(UInt32(counter & 0xFFFF_FFFF))
    s.append(UInt32(counter >> 32))
    s.append(block_len)
    s.append(flags)
    var sched = _schedule()
    for r in range(7):
        var k = r * 16
        _g(s, 0, 4, 8, 12, words[sched[k + 0]], words[sched[k + 1]])
        _g(s, 1, 5, 9, 13, words[sched[k + 2]], words[sched[k + 3]])
        _g(s, 2, 6, 10, 14, words[sched[k + 4]], words[sched[k + 5]])
        _g(s, 3, 7, 11, 15, words[sched[k + 6]], words[sched[k + 7]])
        _g(s, 0, 5, 10, 15, words[sched[k + 8]], words[sched[k + 9]])
        _g(s, 1, 6, 11, 12, words[sched[k + 10]], words[sched[k + 11]])
        _g(s, 2, 7, 8, 13, words[sched[k + 12]], words[sched[k + 13]])
        _g(s, 3, 4, 9, 14, words[sched[k + 14]], words[sched[k + 15]])
    var out = List[UInt32]()
    for i in range(8):
        out.append(s[i] ^ s[i + 8])
    return out^


def _words(data: List[UInt8], off: Int) -> List[UInt32]:
    """Sixteen little-endian words from the 64 bytes at data[off:]."""
    var w = List[UInt32]()
    for i in range(16):
        var o = off + i * 4
        w.append(
            UInt32(data[o])
            | (UInt32(data[o + 1]) << 8)
            | (UInt32(data[o + 2]) << 16)
            | (UInt32(data[o + 3]) << 24)
        )
    return w^


def _words_padded(data: List[UInt8], off: Int, n: Int) -> List[UInt32]:
    """Words for a block of n (<= 64) bytes, zero-padded to 64."""
    var block = List[UInt8]()
    for i in range(_BLOCK_LEN):
        block.append(data[off + i] if i < n else UInt8(0))
    return _words(block, 0)


def _hash_chunk(data: List[UInt8], start: Int, n: Int, counter: UInt64, is_root: Bool) -> List[UInt32]:
    var cv = _iv()
    var pos = 0
    while True:
        var end = min(pos + _BLOCK_LEN, n)
        var length = end - pos
        var is_last = end == n
        var flags: UInt32 = 0
        if pos == 0:
            flags |= _CHUNK_START
        if is_last:
            flags |= _CHUNK_END
            if is_root:
                flags |= _ROOT
        var words: List[UInt32]
        if length == _BLOCK_LEN:
            words = _words(data, start + pos)
        else:
            words = _words_padded(data, start + pos, length)
        cv = _compress(cv, words, counter, UInt32(length), flags)
        if is_last:
            return cv^
        pos = end


def _parent_cv(left: List[UInt32], right: List[UInt32], is_root: Bool) -> List[UInt32]:
    var words = List[UInt32]()
    for i in range(8):
        words.append(left[i])
    for i in range(8):
        words.append(right[i])
    var flags = _PARENT | (_ROOT if is_root else UInt32(0))
    return _compress(_iv(), words, 0, UInt32(_BLOCK_LEN), flags)


def _hash_to_bytes(words: List[UInt32]) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(8):
        var w = words[i]
        out.append(UInt8(w & 0xFF))
        out.append(UInt8((w >> 8) & 0xFF))
        out.append(UInt8((w >> 16) & 0xFF))
        out.append(UInt8((w >> 24) & 0xFF))
    return out^


struct ChunkState(Copyable, Movable):
    var cv: List[UInt32]
    var chunk_counter: UInt64
    var buf: List[UInt8]
    var buf_len: Int
    var blocks_compressed: Int

    def __init__(out self, chunk_counter: UInt64):
        self.cv = _iv()
        self.chunk_counter = chunk_counter
        self.buf = List[UInt8]()
        for _ in range(_BLOCK_LEN):
            self.buf.append(0)
        self.buf_len = 0
        self.blocks_compressed = 0

    def len(self) -> Int:
        return _BLOCK_LEN * self.blocks_compressed + self.buf_len

    def update(mut self, data: List[UInt8], start: Int, count: Int):
        var pos = start
        var end = start + count
        while pos < end:
            if self.buf_len == _BLOCK_LEN:
                var words = _words(self.buf, 0)
                var flags: UInt32 = _CHUNK_START if self.blocks_compressed == 0 else UInt32(0)
                self.cv = _compress(self.cv, words, self.chunk_counter, UInt32(_BLOCK_LEN), flags)
                self.blocks_compressed += 1
                self.buf_len = 0
            if self.buf_len == 0 and end - pos > _BLOCK_LEN:
                while end - pos > _BLOCK_LEN:
                    var words = _words(data, pos)
                    var flags: UInt32 = _CHUNK_START if self.blocks_compressed == 0 else UInt32(0)
                    self.cv = _compress(self.cv, words, self.chunk_counter, UInt32(_BLOCK_LEN), flags)
                    self.blocks_compressed += 1
                    pos += _BLOCK_LEN
            var cur = self.buf_len
            var take = min(_BLOCK_LEN - cur, end - pos)
            for k in range(take):
                self.buf[cur + k] = data[pos + k]
            self.buf_len = cur + take
            pos += take

    def output(self, is_root: Bool) -> List[UInt32]:
        var words = _words_padded(self.buf, 0, self.buf_len)
        var flags: UInt32 = _CHUNK_END
        if self.blocks_compressed == 0:
            flags |= _CHUNK_START
        if is_root:
            flags |= _ROOT
        return _compress(self.cv, words, self.chunk_counter, UInt32(self.buf_len), flags)


struct Hash(Copyable, Equatable, Movable):
    """A 256-bit BLAKE3 digest."""

    var bytes: List[UInt8]

    def __init__(out self, bytes: List[UInt8]):
        self.bytes = bytes.copy()

    def as_bytes(self) -> List[UInt8]:
        return self.bytes.copy()

    def to_hex(self) -> String:
        """64-character lowercase hex."""
        var out = String()
        for i in range(OUT_LEN):
            var b = Int(self.bytes[i])
            out += chr(Int(_HEX.as_bytes()[b >> 4]))
            out += chr(Int(_HEX.as_bytes()[b & 0x0F]))
        return out

    def __eq__(self, other: Self) -> Bool:
        var diff: UInt8 = 0
        for i in range(OUT_LEN):
            diff |= self.bytes[i] ^ other.bytes[i]
        return diff == 0


struct Hasher(Copyable, Movable):
    """Incremental BLAKE3 hasher (default mode)."""

    var chunk_state: ChunkState
    var cv_stack: List[UInt32]  # 54 entries of 8 words, flattened
    var cv_stack_len: Int

    def __init__(out self):
        self.chunk_state = ChunkState(0)
        self.cv_stack = List[UInt32]()
        for _ in range(54 * 8):
            self.cv_stack.append(0)
        self.cv_stack_len = 0

    def reset(mut self):
        self.chunk_state = ChunkState(0)
        self.cv_stack_len = 0

    def _push(mut self, cv: List[UInt32]):
        var base = self.cv_stack_len * 8
        for i in range(8):
            self.cv_stack[base + i] = cv[i]
        self.cv_stack_len += 1

    def _pop(mut self) -> List[UInt32]:
        self.cv_stack_len -= 1
        var base = self.cv_stack_len * 8
        var out = List[UInt32]()
        for i in range(8):
            out.append(self.cv_stack[base + i])
        return out^

    def _add_chunk_cv(mut self, var new_cv: List[UInt32], var total_chunks: UInt64):
        while (total_chunks & 1) == 0:
            var left = self._pop()
            new_cv = _parent_cv(left, new_cv, False)
            total_chunks >>= 1
        self._push(new_cv)

    def update(mut self, data: List[UInt8]):
        """Feeds all of `data`."""
        self._update(data, 0, len(data))

    def _update(mut self, data: List[UInt8], start: Int, count: Int):
        var pos = start
        var end = start + count
        while pos < end:
            if self.chunk_state.len() == _CHUNK_LEN:
                var chunk_cv = self.chunk_state.output(False)
                var total_chunks = self.chunk_state.chunk_counter + 1
                self._add_chunk_cv(chunk_cv^, total_chunks)
                self.chunk_state = ChunkState(total_chunks)
            if self.chunk_state.len() == 0 and end - pos > _CHUNK_LEN:
                var base = self.chunk_state.chunk_counter
                while end - pos > _CHUNK_LEN:
                    var cv = _hash_chunk(data, pos, _CHUNK_LEN, base, False)
                    self._add_chunk_cv(cv^, base + 1)
                    base += 1
                    pos += _CHUNK_LEN
                self.chunk_state.chunk_counter = base
            var take = min(_CHUNK_LEN - self.chunk_state.len(), end - pos)
            self.chunk_state.update(data, pos, take)
            pos += take

    def finalize(self) -> Hash:
        """Digest of everything fed so far; does not change the hasher."""
        if self.cv_stack_len == 0:
            return Hash(_hash_to_bytes(self.chunk_state.output(True)))
        var cv = self.chunk_state.output(False)
        var remaining = self.cv_stack_len
        while remaining > 0:
            remaining -= 1
            var left = List[UInt32]()
            for i in range(8):
                left.append(self.cv_stack[remaining * 8 + i])
            cv = _parent_cv(left, cv, remaining == 0)
        return Hash(_hash_to_bytes(cv))


def hash(data: List[UInt8]) -> Hash:
    """BLAKE3 digest of `data` in one pass."""
    if len(data) <= _CHUNK_LEN:
        return Hash(_hash_to_bytes(_hash_chunk(data, 0, len(data), 0, True)))
    var h = Hasher()
    h.update(data)
    return h.finalize()
