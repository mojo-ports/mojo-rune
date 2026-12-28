# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/tape.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flat UInt64-tagged tape storage plus parser frames.

Each word has a 4-bit tag in bits 60..64 and a 60-bit payload in bits 0..60 (as upstream).
Deviations: the tape keeps its own copy of the input bytes (`input`), so string words
resolve against the tape alone and nodes are plain indices (see `cursor.mojo`); there is
no lifetime tying a document to its input string. `Document` is not a separate type:
a parsed tape's root is always index 0. `Kind` lives here as upstream.
"""


from std.memory import bitcast
from std.os import abort


comptime TAG_SHIFT: UInt64 = 60
comptime PAYLOAD_MASK: UInt64 = (UInt64(1) << 60) - 1
comptime INLINE_BITS: UInt64 = 30
comptime INLINE_MAX: Int = (1 << 30) - 1
comptime INLINE_MASK: UInt64 = (UInt64(1) << 30) - 1

comptime TAG_NULL: UInt64 = 0
comptime TAG_FALSE: UInt64 = 1
comptime TAG_TRUE: UInt64 = 2
comptime TAG_I64: UInt64 = 3
comptime TAG_U64: UInt64 = 4
comptime TAG_F64: UInt64 = 5
comptime TAG_STR_BORROWED_INLINE: UInt64 = 6
comptime TAG_STR_BORROWED_WIDE: UInt64 = 7
comptime TAG_STR_ESCAPED_INLINE: UInt64 = 8
comptime TAG_STR_ESCAPED_WIDE: UInt64 = 9
comptime TAG_OPEN_ARRAY: UInt64 = 10
comptime TAG_CLOSE_ARRAY: UInt64 = 11
comptime TAG_OPEN_OBJECT: UInt64 = 12
comptime TAG_CLOSE_OBJECT: UInt64 = 13


enum Kind(Copyable, ImplicitlyCopyable, Equatable):
    case Null
    case Bool
    case Int
    case Uint
    case Float
    case String
    case Array
    case Object


struct Frame(Copyable, Defaultable):
    """Open container during parsing. Object frames also record where their keys start."""

    var is_object: Bool
    var open_idx: Int
    var count: Int
    var keys_start: Int

    def __init__(out self):
        self.is_object = False
        self.open_idx = 0
        self.count = 0
        self.keys_start = 0


struct KeyEntry(Copyable, Defaultable):
    var hash: UInt64
    var word_idx: Int
    var src_offset: Int

    def __init__(out self):
        self.hash = 0
        self.word_idx = 0
        self.src_offset = 0


def pack(tag: UInt64, payload: UInt64) -> UInt64:
    return (tag << TAG_SHIFT) | (payload & PAYLOAD_MASK)


def tag_of(word: UInt64) -> UInt64:
    return word >> TAG_SHIFT


def payload_of(word: UInt64) -> UInt64:
    return word & PAYLOAD_MASK


def bytes_slice_to_string(src: List[UInt8], off: Int, length: Int) -> String:
    """Copies src[off:off+length] into a String (the bytes are valid UTF-8 by construction)."""
    var out = List[UInt8](capacity=length)
    for k in range(off, off + length):
        out.append(src[k])
    return String(unsafe_from_utf8=out)


struct Tape(Copyable, Defaultable):
    var words: List[UInt64]
    var arena: List[UInt8]
    var input: List[UInt8]
    var frames: List[Frame]
    var keys: List[KeyEntry]
    var unique_keys: Bool

    def __init__(out self):
        self.words = List[UInt64]()
        self.arena = List[UInt8]()
        self.input = List[UInt8]()
        self.frames = List[Frame]()
        self.keys = List[KeyEntry]()
        self.unique_keys = False

    def clear(mut self):
        self.words = List[UInt64]()
        self.arena = List[UInt8]()
        self.input = List[UInt8]()
        self.frames = List[Frame]()
        self.keys = List[KeyEntry]()
        self.unique_keys = False

    def is_empty(self) -> Bool:
        return len(self.words) == 0

    def len(self) -> Int:
        """Number of tape words."""
        return len(self.words)

    def arena_len(self) -> Int:
        return len(self.arena)

    def push_null(mut self):
        self.words.append(pack(TAG_NULL, 0))

    def push_bool(mut self, value: Bool):
        self.words.append(pack(TAG_TRUE if value else TAG_FALSE, 0))

    def push_i64(mut self, value: Int64):
        self.words.append(pack(TAG_I64, 0))
        self.words.append(UInt64(value))

    def push_u64(mut self, value: UInt64):
        self.words.append(pack(TAG_U64, 0))
        self.words.append(value)

    def push_f64(mut self, value: Float64):
        self.words.append(pack(TAG_F64, 0))
        self.words.append(bitcast_f64_to_u64(value))

    def push_str_borrowed(mut self, off: Int, length: Int):
        if off <= INLINE_MAX and length <= INLINE_MAX:
            var payload = (UInt64(off) << INLINE_BITS) | UInt64(length)
            self.words.append(pack(TAG_STR_BORROWED_INLINE, payload))
        else:
            self.words.append(pack(TAG_STR_BORROWED_WIDE, 0))
            self.words.append(UInt64(off))
            self.words.append(UInt64(length))

    def push_str_escaped(mut self, off: Int, length: Int):
        if off <= INLINE_MAX and length <= INLINE_MAX:
            var payload = (UInt64(off) << INLINE_BITS) | UInt64(length)
            self.words.append(pack(TAG_STR_ESCAPED_INLINE, payload))
        else:
            self.words.append(pack(TAG_STR_ESCAPED_WIDE, 0))
            self.words.append(UInt64(off))
            self.words.append(UInt64(length))

    def push_open_array(mut self) -> Int:
        var open_idx = len(self.words)
        self.words.append(pack(TAG_OPEN_ARRAY, 0))
        self.words.append(0)
        return open_idx

    def close_array(mut self, open_idx: Int, count: Int):
        var close_idx = len(self.words)
        self.words[open_idx] = pack(TAG_OPEN_ARRAY, UInt64(close_idx))
        self.words[open_idx + 1] = UInt64(count)
        self.words.append(pack(TAG_CLOSE_ARRAY, UInt64(open_idx)))

    def push_open_object(mut self) -> Int:
        var open_idx = len(self.words)
        self.words.append(pack(TAG_OPEN_OBJECT, 0))
        self.words.append(0)
        return open_idx

    def close_object(mut self, open_idx: Int, count: Int):
        var close_idx = len(self.words)
        self.words[open_idx] = pack(TAG_OPEN_OBJECT, UInt64(close_idx))
        self.words[open_idx + 1] = UInt64(count)
        self.words.append(pack(TAG_CLOSE_OBJECT, UInt64(open_idx)))

    def tag(self, idx: Int) -> UInt64:
        return tag_of(self.words[idx])

    def container_count(self, open_idx: Int) -> Int:
        return Int(self.words[open_idx + 1])

    def next_index(self, idx: Int) -> Int:
        var word = self.words[idx]
        var t = tag_of(word)
        if (
            t == TAG_NULL
            or t == TAG_FALSE
            or t == TAG_TRUE
            or t == TAG_STR_BORROWED_INLINE
            or t == TAG_STR_ESCAPED_INLINE
            or t == TAG_CLOSE_ARRAY
            or t == TAG_CLOSE_OBJECT
        ):
            return idx + 1
        if t == TAG_I64 or t == TAG_U64 or t == TAG_F64:
            return idx + 2
        if t == TAG_STR_BORROWED_WIDE or t == TAG_STR_ESCAPED_WIDE:
            return idx + 3
        # OPEN_ARRAY / OPEN_OBJECT: header payload is the matching close index.
        return Int(payload_of(word)) + 1

    def str_at(self, idx: Int) -> String:
        """Resolves the string word at `idx` against the input or the escape arena."""
        var word = self.words[idx]
        var t = tag_of(word)
        if t == TAG_STR_BORROWED_INLINE:
            var p = payload_of(word)
            return bytes_slice_to_string(self.input, Int(p >> INLINE_BITS), Int(p & INLINE_MASK))
        if t == TAG_STR_ESCAPED_INLINE:
            var p = payload_of(word)
            return bytes_slice_to_string(self.arena, Int(p >> INLINE_BITS), Int(p & INLINE_MASK))
        if t == TAG_STR_BORROWED_WIDE:
            return bytes_slice_to_string(self.input, Int(self.words[idx + 1]), Int(self.words[idx + 2]))
        if t == TAG_STR_ESCAPED_WIDE:
            return bytes_slice_to_string(self.arena, Int(self.words[idx + 1]), Int(self.words[idx + 2]))
        abort("expected string tape tag")


def bitcast_f64_to_u64(value: Float64) -> UInt64:
    return bitcast[DType.uint64](value)


def bitcast_u64_to_f64(value: UInt64) -> Float64:
    return bitcast[DType.float64](value)
