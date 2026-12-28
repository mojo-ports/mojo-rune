# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/env.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The module's imports: whether the UTF-8 character at `ptr` (`len` bytes) may start or continue an
identifier, as JavaScript's `\\p{ID_Start}` and `[\\u200C\\u200D\\p{ID_Continue}]` answer in Highlights'
own host. The external hooks (fence languages and custom lexers) answer `0`: only built-in lexers run.
"""

from rune_unicode.lib import is_id_continue, is_id_start


def _char_at(mem: List[UInt8], ptr: Int32, length: Int32) -> Optional[UInt32]:
    """`std::str::from_utf8(mem.get(at..end))?.chars().next()`: the whole range must be valid UTF-8."""
    var at = Int(ptr.cast[DType.uint32]())
    var n = Int(length.cast[DType.uint32]())
    if at + n > len(mem):
        return None
    var i = at
    var first: Optional[UInt32] = None
    var end = at + n
    while i < end:
        var b0 = mem[i]
        var cl: Int
        var cp: UInt32 = UInt32(b0)
        if b0 < 0x80:
            cl = 1
        elif b0 >= 0xC2 and b0 < 0xE0:
            cl = 2
            cp = UInt32(b0 & 0x1F)
        elif b0 >= 0xE0 and b0 < 0xF0:
            cl = 3
            cp = UInt32(b0 & 0x0F)
        elif b0 >= 0xF0 and b0 < 0xF5:
            cl = 4
            cp = UInt32(b0 & 0x07)
        else:
            return None
        if i + cl > end:
            return None
        for k in range(1, cl):
            var c = mem[i + k]
            if c & 0xC0 != 0x80:
                return None
            cp = (cp << 6) | UInt32(c & 0x3F)
        if cl == 2 and cp < 0x80:
            return None
        if cl == 3 and (cp < 0x800 or (cp >= 0xD800 and cp <= 0xDFFF)):
            return None
        if cl == 4 and (cp < 0x10000 or cp > 0x10FFFF):
            return None
        if first is None:
            first = cp
        i += cl
    return first


def env_is_id_start(mem: List[UInt8], ptr: Int32, length: Int32) -> Int32:
    var c = _char_at(mem, ptr, length)
    if c is None:
        return 0
    return Int32(1) if is_id_start(c.value()) else Int32(0)


def env_is_id_continue(mem: List[UInt8], ptr: Int32, length: Int32) -> Int32:
    var c = _char_at(mem, ptr, length)
    if c is None:
        return 0
    var ch = c.value()
    if ch == 0x200C or ch == 0x200D or is_id_continue(ch):
        return 1
    return 0


def env_fence_language(mem: List[UInt8], ptr: Int32, length: Int32) -> Int32:
    """External fenced-language lookup: `0` when only the built-in lexers are active."""
    return 0


def env_fence_lex(
    mem: List[UInt8],
    lang: Int32,
    from_: Int32,
    to: Int32,
    reset: Int32,
    state: Int32,
    out_ptr: Int32,
) -> Int32:
    """External fenced-block lexer hook; never called when `env_fence_language` returns `0`."""
    return 0


def env_lex_line(
    mem: List[UInt8],
    ptr: Int32,
    length: Int32,
    reset: Int32,
    state: Int32,
    state_len: Int32,
) -> Int32:
    """External per-line live lexer hook; `0` for the built-in lexers."""
    return 0
