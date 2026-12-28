# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/parser.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative RFC 8259 parser that fills a `Tape`.

Deviations: the Rust `ParseOptions` builder methods are `with_max_depth`, `with_max_values`
and `with_reject_duplicate_keys` (Mojo struct fields cannot share the method names).
`parse_owned` returns a `Value` (see `value.mojo`); the `Document` wrapper is the tape itself.
Object keys are compared by their decoded bytes; the FNV-1a hash only filters, as upstream.
"""

from rune_json.error import JsonError, JsonErrorKind
from rune_json.lex import parse_literal, parse_number, parse_string, skip_ws
from rune_json.tape import Frame, KeyEntry, Tape

comptime DEFAULT_MAX_DEPTH: Int = 128
comptime DUP_LINEAR_LIMIT: Int = 32
comptime FNV_OFFSET_BASIS: UInt64 = 0xCBF29CE484222325
comptime FNV_PRIME: UInt64 = 0x100000001B3


struct ParseOptions(Copyable, Defaultable):
    var max_depth: Int
    var max_values: Int
    var reject_duplicate_keys: Bool

    def __init__(out self):
        self.max_depth = DEFAULT_MAX_DEPTH
        self.max_values = 9223372036854775807
        self.reject_duplicate_keys = False

    def with_max_depth(self, max_depth: Int) -> Self:
        var out = self.copy()
        out.max_depth = max_depth
        return out^

    def with_max_values(self, max_values: Int) -> Self:
        var out = self.copy()
        out.max_values = max_values
        return out^

    def with_reject_duplicate_keys(self, reject: Bool) -> Self:
        var out = self.copy()
        out.reject_duplicate_keys = reject
        return out^


comptime EXPECT_VALUE: Int = 0
comptime EXPECT_ARRAY_FIRST: Int = 1
comptime EXPECT_ARRAY_COMMA_OR_END: Int = 2
comptime EXPECT_OBJECT_FIRST: Int = 3
comptime EXPECT_OBJECT_COMMA_OR_END: Int = 4
comptime EXPECT_EOF: Int = 5


struct ParseState(Copyable, Defaultable):
    var pos: Int
    var values: Int
    var state: Int

    def __init__(out self):
        self.pos = 0
        self.values = 0
        self.state = EXPECT_VALUE


def fnv1a_64(input: List[UInt8], begin: Int, end: Int) -> UInt64:
    var hash = FNV_OFFSET_BASIS
    for k in range(begin, end):
        hash ^= UInt64(input[k])
        hash = hash * FNV_PRIME
    return hash


def bytes_equal(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for k in range(len(a)):
        if a[k] != b[k]:
            return False
    return True


def key_bytes(tape: Tape, word_idx: Int) -> List[UInt8]:
    """Decoded bytes of the key string word at `word_idx`."""
    return List[UInt8](tape.str_at(word_idx).as_bytes())


def peek(input: List[UInt8], pos: Int) -> Int:
    """Byte at `pos` as Int, or -1 at end of input."""
    if pos < len(input):
        return Int(input[pos])
    return -1


def parse_into_with(mut tape: Tape, input: List[UInt8], options: ParseOptions) raises JsonError:
    """Parses `input` into `tape` (cleared first). Root is at tape index 0 on success."""
    tape.clear()
    tape.unique_keys = options.reject_duplicate_keys
    tape.input = input.copy()
    var st = ParseState()
    try:
        run(tape, input, options, st)
    except e:
        tape.clear()
        raise e^


def parse_with(input: List[UInt8], options: ParseOptions) raises JsonError -> Tape:
    """Parses and returns the tape (Rust `parse_with`; the tape is the document)."""
    var tape = Tape()
    parse_into_with(tape, input, options)
    return tape^


def run(mut tape: Tape, input: List[UInt8], options: ParseOptions, mut st: ParseState) raises JsonError:
    while True:
        skip_ws(input, st.pos)
        if st.state == EXPECT_VALUE:
            parse_value(tape, input, options, st)
        elif st.state == EXPECT_ARRAY_FIRST:
            var c = peek(input, st.pos)
            if c < 0:
                raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
            if c == 93:
                st.pos += 1
                close_array(tape)
                st.state = after_value(tape)
            else:
                parse_value(tape, input, options, st)
        elif st.state == EXPECT_ARRAY_COMMA_OR_END:
            var c = peek(input, st.pos)
            if c < 0:
                raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
            if c == 44:
                st.pos += 1
                st.state = EXPECT_VALUE
            elif c == 93:
                st.pos += 1
                close_array(tape)
                st.state = after_value(tape)
            else:
                raise JsonError.at(JsonErrorKind.ExpectedCommaOrEnd, input, st.pos)
        elif st.state == EXPECT_OBJECT_FIRST:
            var c = peek(input, st.pos)
            if c < 0:
                raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
            if c == 125:
                st.pos += 1
                close_object(tape, input, options, st)
                st.state = after_value(tape)
            elif c == 34:
                parse_member_key(tape, input, options, st)
                st.state = EXPECT_VALUE
            else:
                raise JsonError.at(JsonErrorKind.ExpectedObjectKey, input, st.pos)
        elif st.state == EXPECT_OBJECT_COMMA_OR_END:
            var c = peek(input, st.pos)
            if c < 0:
                raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
            if c == 44:
                st.pos += 1
                skip_ws(input, st.pos)
                parse_member_key(tape, input, options, st)
                st.state = EXPECT_VALUE
            elif c == 125:
                st.pos += 1
                close_object(tape, input, options, st)
                st.state = after_value(tape)
            else:
                raise JsonError.at(JsonErrorKind.ExpectedCommaOrEnd, input, st.pos)
        else:
            # EXPECT_EOF
            if st.pos == len(input):
                return
            raise JsonError.at(JsonErrorKind.TrailingCharacters, input, st.pos)


def parse_value(mut tape: Tape, input: List[UInt8], options: ParseOptions, mut st: ParseState) raises JsonError:
    var c = peek(input, st.pos)
    if c < 0:
        raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
    if c == 91:  # [
        count_value(input, options, st)
        if len(tape.frames) >= options.max_depth:
            raise JsonError.at(JsonErrorKind.MaxDepthExceeded, input, st.pos)
        st.pos += 1
        bump_parent_count(tape)
        var open_idx = tape.push_open_array()
        var f = Frame()
        f.is_object = False
        f.open_idx = open_idx
        f.count = 0
        tape.frames.append(f^)
        st.state = EXPECT_ARRAY_FIRST
    elif c == 123:  # {
        count_value(input, options, st)
        if len(tape.frames) >= options.max_depth:
            raise JsonError.at(JsonErrorKind.MaxDepthExceeded, input, st.pos)
        st.pos += 1
        bump_parent_count(tape)
        var open_idx = tape.push_open_object()
        var f = Frame()
        f.is_object = True
        f.open_idx = open_idx
        f.count = 0
        f.keys_start = len(tape.keys)
        tape.frames.append(f^)
        st.state = EXPECT_OBJECT_FIRST
    elif c == 34:  # "
        count_value(input, options, st)
        bump_parent_count(tape)
        parse_string(input, st.pos, tape)
        st.state = after_value(tape)
    elif c == 116:  # t
        count_value(input, options, st)
        parse_literal(input, st.pos, "true")
        bump_parent_count(tape)
        tape.push_bool(True)
        st.state = after_value(tape)
    elif c == 102:  # f
        count_value(input, options, st)
        parse_literal(input, st.pos, "false")
        bump_parent_count(tape)
        tape.push_bool(False)
        st.state = after_value(tape)
    elif c == 110:  # n
        count_value(input, options, st)
        parse_literal(input, st.pos, "null")
        bump_parent_count(tape)
        tape.push_null()
        st.state = after_value(tape)
    elif c == 45 or (c >= 48 and c <= 57):  # - or digit
        count_value(input, options, st)
        bump_parent_count(tape)
        parse_number(input, st.pos, tape)
        st.state = after_value(tape)
    else:
        raise JsonError.at(JsonErrorKind.ExpectedValue, input, st.pos)


def parse_member_key(mut tape: Tape, input: List[UInt8], options: ParseOptions, mut st: ParseState) raises JsonError:
    var c = peek(input, st.pos)
    if c < 0:
        raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
    if c != 34:
        raise JsonError.at(JsonErrorKind.ExpectedObjectKey, input, st.pos)
    var src_offset = st.pos
    var word_idx = len(tape.words)
    parse_string(input, st.pos, tape)
    if options.reject_duplicate_keys:
        record_object_key(tape, word_idx, src_offset)
    skip_ws(input, st.pos)
    c = peek(input, st.pos)
    if c < 0:
        raise JsonError.at(JsonErrorKind.UnexpectedEof, input, st.pos)
    if c == 58:
        st.pos += 1
        return
    raise JsonError.at(JsonErrorKind.ExpectedColon, input, st.pos)


def record_object_key(mut tape: Tape, word_idx: Int, src_offset: Int) raises JsonError:
    var keys_start = tape.frames[len(tape.frames) - 1].keys_start
    var key = key_bytes(tape, word_idx)
    var hash = fnv1a_64(key, 0, len(key))
    var existing = len(tape.keys) - keys_start
    if existing < DUP_LINEAR_LIMIT:
        for k in range(keys_start, len(tape.keys)):
            var entry = tape.keys[k].copy()
            if entry.hash == hash and bytes_equal(key_bytes(tape, entry.word_idx), key):
                raise JsonError.at(JsonErrorKind.DuplicateKey, tape.input, src_offset)
    var entry = KeyEntry()
    entry.hash = hash
    entry.word_idx = word_idx
    entry.src_offset = src_offset
    tape.keys.append(entry^)


def close_array(mut tape: Tape):
    var f = tape.frames.pop()
    tape.close_array(f.open_idx, f.count)


def close_object(mut tape: Tape, input: List[UInt8], options: ParseOptions, st: ParseState) raises JsonError:
    var f = tape.frames.pop()
    if options.reject_duplicate_keys:
        var dup = find_duplicate_large(tape, f.keys_start)
        while len(tape.keys) > f.keys_start:
            _ = tape.keys.pop()
        if dup >= 0:
            raise JsonError.at(JsonErrorKind.DuplicateKey, input, dup)
    tape.close_object(f.open_idx, f.count)


def find_duplicate_large(tape: Tape, keys_start: Int) -> Int:
    """Earliest source offset that repeats an earlier key of the same object (-1 if none).

    Upstream sorts the keys and scans neighbours; the result is the same: the first key
    (in source order) whose decoded string equals an earlier key's. Only for objects with
    more than DUP_LINEAR_LIMIT keys, as upstream."""
    var count = len(tape.keys) - keys_start
    if count <= DUP_LINEAR_LIMIT:
        return -1
    var best = -1
    for i in range(keys_start, len(tape.keys)):
        var a = key_bytes(tape, tape.keys[i].word_idx)
        for j in range(keys_start, i):
            if bytes_equal(key_bytes(tape, tape.keys[j].word_idx), a):
                var off = tape.keys[i].src_offset
                if best < 0 or off < best:
                    best = off
                break
    return best


def count_value(input: List[UInt8], options: ParseOptions, mut st: ParseState) raises JsonError:
    if st.values >= options.max_values:
        raise JsonError.at(JsonErrorKind.MaxValuesExceeded, input, st.pos)
    st.values += 1


def bump_parent_count(mut tape: Tape):
    if len(tape.frames) > 0:
        tape.frames[len(tape.frames) - 1].count += 1


def after_value(tape: Tape) -> Int:
    if len(tape.frames) == 0:
        return EXPECT_EOF
    if tape.frames[len(tape.frames) - 1].is_object:
        return EXPECT_OBJECT_COMMA_OR_END
    return EXPECT_ARRAY_COMMA_OR_END
