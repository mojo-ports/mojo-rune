# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/tests/patch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration, wire-format, round-trip and adversarial tests (the non-std part of tests/patch.rs).

The std Reader tests are in test_patch_reader.mojo.
"""
from std.testing import TestSuite
from rune_patch.apply import (
    HEADER_LEN, MAGIC, NO_LIMIT, VERSION, SliceReader, patch, patch_into, patch_into_with_limit,
    patch_with_limit,
)
from rune_patch.diff import (
    Match, default_diff_params, diff, diff_into, diff_into_with_params, diff_matches,
    diff_with_params, new_diff_params,
)
from rune_patch.error import (
    MSG_INVALID_MATCH, MSG_INVALID_PARAMS, MSG_OLD_OUT_OF_BOUNDS, MSG_SEEK_OUT_OF_BOUNDS,
    MSG_UNEXPECTED_EOF, MSG_VARINT_OVERFLOW, msg_output_exceeded, msg_output_overflow,
    msg_wrong_magic, msg_wrong_version,
)
from rune_patch.writer import Control, Translator, Writer


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _header() -> List[UInt8]:
    return [0xDF, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00]


def _with_header(body: List[UInt8]) -> List[UInt8]:
    var out = _header()
    for b in body:
        out.append(b)
    return out^


def _wire_vec_1() -> List[UInt8]:
    return [
        0xDF, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x03, 0x00, 0x00, 0xF5, 0x02, 0x64, 0x21, 0x05,
        0x02, 0x00, 0x00, 0x00, 0x00,
    ]


def _wire_vec_2() -> List[UInt8]:
    return [
        0xDF, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x01, 0xFF, 0x00, 0x02, 0x02, 0xFF, 0x01, 0x01,
        0x42, 0x05, 0x01, 0x01, 0x00, 0x00,
    ]


def _u64_max_varint() -> List[UInt8]:
    return [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]


def _i64_max_varint() -> List[UInt8]:
    return [0xFE, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]


def _i64_min_varint() -> List[UInt8]:
    return [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]


def _slice(v: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(a, b):
        out.append(v[i])
    return out^


def _filled(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8](length=n, fill=v)
    return out^


def _concat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = a.copy()
    for x in b:
        out.append(x)
    return out^


def _expect_bytes(got: List[UInt8], want: List[UInt8], what: String) raises:
    if len(got) != len(want):
        raise Error(what + ": length " + String(len(got)) + " != " + String(len(want)))
    for i in range(len(got)):
        if got[i] != want[i]:
            raise Error(what + ": byte " + String(i) + " differs")


def _expect_msg(got: String, want: String, what: String) raises:
    if got != want:
        raise Error(what + ": got '" + got + "', want '" + want + "'")


def _patch_err(old: List[UInt8], data: List[UInt8]) -> String:
    """Returns the error message of patch(old, data), or "" on success."""
    try:
        _ = patch(old, data)
        return ""
    except e:
        return String(e)


def _patch_limit_err(old: List[UInt8], data: List[UInt8], limit: UInt64) -> String:
    try:
        _ = patch_with_limit(old, data, limit)
        return ""
    except e:
        return String(e)


def _reader_err(data: List[UInt8], old: List[UInt8]) -> String:
    try:
        _ = SliceReader(data.copy(), old.copy(), NO_LIMIT)
        return ""
    except e:
        return String(e)


def _translate_err(mut tr: Translator, m: Match) -> String:
    try:
        tr.translate(m)
        return ""
    except e:
        return String(e)


struct XorShift64(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next_u64(mut self) -> UInt64:
        var x = self.state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.state = x
        return x

    def fill_bytes(mut self, n: Int) -> List[UInt8]:
        var out = List[UInt8](length=n, fill=0)
        var i = 0
        while i < n:
            var word = self.next_u64()
            var take = min(n - i, 8)
            for k in range(take):
                out[i + k] = UInt8((word >> UInt64(8 * k)) & 0xFF)
            i += take
        return out^


def _read_all_slice(patch_bytes: List[UInt8], old: List[UInt8], chunk_size: Int) raises -> List[UInt8]:
    var reader = SliceReader(patch_bytes.copy(), old.copy(), NO_LIMIT)
    if reader.bytes_written() != 0:
        raise Error("bytes_written not 0 at start")
    if reader.patch_remaining() != len(patch_bytes) - HEADER_LEN:
        raise Error("patch_remaining at start")
    var out = List[UInt8]()
    var buf = List[UInt8](length=chunk_size, fill=0)
    while True:
        var n = reader.read(buf)
        if n == 0:
            break
        for i in range(n):
            out.append(buf[i])
        if reader.bytes_written() != UInt64(len(out)):
            raise Error("bytes_written mismatch")
    if reader.patch_remaining() != 0:
        raise Error("patch not fully consumed")
    if reader.read(buf) != 0:
        raise Error("read after end is not 0")
    return out^


def _assert_roundtrip(old: List[UInt8], new: List[UInt8]) raises -> List[UInt8]:
    var delta = diff(old, new)
    _expect_bytes(_slice(delta, 0, HEADER_LEN), _header(), "header")
    var applied = patch(old, delta)
    _expect_bytes(applied, new, "patch")
    var exact = patch_with_limit(old, delta, UInt64(len(new)))
    _expect_bytes(exact, new, "exact limit")
    if len(new) > 0:
        var msg = _patch_limit_err(old, delta, UInt64(len(new) - 1))
        if not msg.startswith("patched output ("):
            raise Error("expected output limit error, got: " + msg)
    var streamed = _read_all_slice(delta, old, 17)
    _expect_bytes(streamed, new, "streamed")
    return delta^


def test_header_constants_match_bipatch_1_0() raises:
    var mg = MAGIC
    var vr = VERSION
    var hl = HEADER_LEN
    if mg != 0xB1DF or vr != 0x1000 or hl != 8:
        raise Error("header constants")
    _expect_bytes(_slice(_header(), 0, 4), [0xDF, 0xB1, 0x00, 0x00], "magic bytes")
    _expect_bytes(_slice(_header(), 4, 8), [0x00, 0x10, 0x00, 0x00], "version bytes")


def test_bipatch_wire_vectors_decode_and_encode() raises:
    var wire1 = _wire_vec_1()
    var wire2 = _wire_vec_2()
    _expect_bytes(patch(_bytes("abcdef"), wire1), _bytes("abXd!ab"), "vec1")
    _expect_bytes(_read_all_slice(wire1, _bytes("abcdef"), 1), _bytes("abXd!ab"), "vec1 chunk 1")
    _expect_bytes(_read_all_slice(wire1, _bytes("abcdef"), 3), _bytes("abXd!ab"), "vec1 chunk 3")
    _expect_bytes(_read_all_slice(wire1, _bytes("abcdef"), 64), _bytes("abXd!ab"), "vec1 chunk 64")

    var old2: List[UInt8] = [0x00, 0xFF, 0x80, 0x7F]
    var want2: List[UInt8] = [0xFF, 0x7F, 0x80, 0x42, 0x00]
    _expect_bytes(patch(old2, wire2), want2, "vec2")
    _expect_bytes(_read_all_slice(wire2, old2, 1), want2, "vec2 reader")

    # Exact canonical single-record outputs matching bidiff 1.0.0.
    _expect_bytes(diff(_bytes(""), _bytes("")), _header(), "diff empty")
    _expect_bytes(diff(_bytes("abcd"), _bytes("")), _header(), "diff to empty")
    var want_new: List[UInt8] = [0x00, 0x04, UInt8(ord("a")), UInt8(ord("b")), UInt8(ord("c")), UInt8(ord("d")), 0x00]
    _expect_bytes(diff(_bytes(""), _bytes("abcd")), _with_header(want_new), "diff from empty")
    var want_same: List[UInt8] = [0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
    _expect_bytes(diff(_bytes("abcd"), _bytes("abcd")), _with_header(want_same), "diff identical")


def test_writer_encodes_multibyte_varints_and_zigzag_extremes() raises:
    var zeros_300 = _filled(300, 0)
    var w = Writer()
    w.write(Control(zeros_300.copy(), [0x99], 150))
    w.write(Control(List[UInt8](), List[UInt8](), -150))
    w.write(Control(List[UInt8](), List[UInt8](), -130))
    w.write(Control(List[UInt8](), List[UInt8](), Int64.max))
    w.write(Control(List[UInt8](), List[UInt8](), Int64.min))
    var encoded = w.into_inner()
    if len(encoded) != 346:
        raise Error("writer length " + String(len(encoded)))

    _expect_bytes(_slice(encoded, 0, 8), _header(), "writer header")
    _expect_bytes(_slice(encoded, 8, 10), [0xAC, 0x02], "add_len 300")
    for i in range(10, 310):
        if encoded[i] != 0:
            raise Error("zero add byte")
    _expect_bytes(_slice(encoded, 310, 314), [0x01, 0x99, 0xAC, 0x02], "record 1 tail")
    _expect_bytes(_slice(encoded, 314, 318), [0x00, 0x00, 0xAB, 0x02], "seek -150")
    _expect_bytes(_slice(encoded, 318, 322), [0x00, 0x00, 0x83, 0x02], "seek -130")
    _expect_bytes(_slice(encoded, 322, 324), [0x00, 0x00], "empty record")
    _expect_bytes(_slice(encoded, 324, 334), _i64_max_varint(), "seek i64 max")
    _expect_bytes(_slice(encoded, 334, 336), [0x00, 0x00], "empty record 2")
    _expect_bytes(_slice(encoded, 336, 346), _i64_min_varint(), "seek i64 min")

    # Multi-byte add_len and seek round-trip through patch.
    var old = _filled(450, 0x2A)
    var w2 = Writer()
    w2.write(Control(zeros_300.copy(), List[UInt8](), -150))
    w2.write(Control(_filled(150, 1), [0x77], 0))
    var valid = w2.into_inner()
    var patched = patch(old, valid)
    if len(patched) != 451:
        raise Error("patched length")
    for i in range(300):
        if patched[i] != 0x2A:
            raise Error("first 300 bytes")
    for i in range(300, 450):
        if patched[i] != 0x2B:
            raise Error("bytes 300..450")
    if patched[450] != 0x77:
        raise Error("literal byte")


def test_roundtrip_empty_identical_and_all_new() raises:
    _ = _assert_roundtrip(_bytes(""), _bytes(""))
    _ = _assert_roundtrip(_bytes("x"), _bytes("x"))
    _ = _assert_roundtrip(_bytes(""), _bytes("brand new payload bytes"))
    _ = _assert_roundtrip(_bytes("discarded old payload bytes"), _bytes(""))

    var repeated = _filled(4096, 0xAA)
    _ = _assert_roundtrip(repeated, repeated)

    var zeros = _filled(1024, 0x00)
    var ones = _filled(1024, 0xFF)
    _ = _assert_roundtrip(zeros, ones)
    _ = _assert_roundtrip(ones, zeros)


def test_roundtrip_single_byte_edits_and_repetitive_inputs() raises:
    var base = _bytes("The quick brown fox jumps over the lazy dog 0123456789!")
    var n = len(base)
    for pos in [0, 1, n // 2, n - 1, n]:
        var inserted = base.copy()
        inserted.insert(pos, 0xEE)
        _ = _assert_roundtrip(base, inserted)
    for pos in [0, 1, n // 2, n - 1]:
        var deleted = base.copy()
        _ = deleted.pop(pos)
        _ = _assert_roundtrip(base, deleted)

        var edited = base.copy()
        edited[pos] = edited[pos] + 0x81
        _ = _assert_roundtrip(base, edited)

    var tricky = List[List[UInt8]]()
    tricky.append(_bytes("banana"))
    tricky.append(_bytes("mississippi"))
    tricky.append(_bytes("aaaaaa"))
    tricky.append(_bytes("abababab"))
    tricky.append(_bytes("abacabadabacaba"))
    tricky.append([0x00, 0xFF, 0x00, 0xFF, 0x00, 0xFF])
    for a in tricky:
        for b in tricky:
            _ = _assert_roundtrip(a.copy(), b.copy())


def test_roundtrip_shuffled_and_duplicated_blocks() raises:
    var rng = XorShift64(0x5EED_CAFE_1234_5678)
    var block_len = 512
    var blocks = List[List[UInt8]]()
    for _ in range(8):
        blocks.append(rng.fill_bytes(block_len))
    var old = List[UInt8]()
    for blk in blocks:
        for x in blk:
            old.append(x)

    var order: List[Int] = [7, 2, 5, 0, 2, 6, 3, 1, 4, 7]
    var new = List[UInt8]()
    for idx in order:
        for x in blocks[idx]:
            new.append(x)
    # Mutate a few bytes inside shuffled blocks to exercise non-zero differential runs.
    new[12] = new[12] ^ 0xFF
    new[block_len * 3 + 100] = new[block_len * 3 + 100] - 7
    new[block_len * 8 + 511] = new[block_len * 8 + 511] + 13

    _ = _assert_roundtrip(old, new)


def test_roundtrip_large_pseudo_binary_256_kib() raises:
    comptime SIZE = 256 * 1024
    var rng = XorShift64(0xDEAD_BEEF_CAFE_BABE)
    var old = rng.fill_bytes(SIZE)

    var new = old.copy()
    # Scattered single-byte edits across the image.
    for _ in range(200):
        var idx = Int(rng.next_u64() % UInt64(len(new)))
        var delta_byte = UInt8(rng.next_u64() & 0xFF) | 1
        new[idx] = new[idx] + delta_byte
    # Delete a 1 KiB slice near the beginning (new.drain(4096..5120)).
    var step1 = List[UInt8]()
    for i in range(len(new)):
        if i < 4096 or i >= 5120:
            step1.append(new[i])
    # Insert 2 KiB at index 120_000 (new.splice(120_000..120_000, inserted)).
    var inserted = rng.fill_bytes(2048)
    var step2 = List[UInt8]()
    for i in range(len(step1)):
        if i == 120_000:
            for x in inserted:
                step2.append(x)
        step2.append(step1[i])
    # Duplicate the 4 KiB tail of old at index 20_000 (new.splice(20_000..20_000, moved)).
    var moved = List[UInt8]()
    for i in range(SIZE - 4096, SIZE):
        moved.append(old[i])
    var step3 = List[UInt8]()
    for i in range(len(step2)):
        if i == 20_000:
            for x in moved:
                step3.append(x)
        step3.append(step2[i])
    new = step3^

    var delta = _assert_roundtrip(old, new)
    # Stream through SliceReader with an unaligned buffer size.
    _expect_bytes(_read_all_slice(delta, old, 137), new, "chunk 137")
    # Diffing a nearly-identical 256 KiB image should remain mostly differential zeros.
    var zero_count = 0
    for b in delta:
        if b == 0:
            zero_count += 1
    if zero_count <= SIZE // 2:
        raise Error("expected mostly zero diff bytes")


def test_chunked_diff_params_and_translator_api() raises:
    var bad0 = _diff_params_err(0, False, 0)
    _expect_msg(bad0, MSG_INVALID_PARAMS, "sort_partitions 0")
    var bad1 = _diff_params_err(1, True, 0)
    _expect_msg(bad1, MSG_INVALID_PARAMS, "chunk 0")
    var params = new_diff_params(4, True, 64)
    if params.sort_partitions != 4 or not params.has_chunk or params.scan_chunk_size != 64:
        raise Error("params accessors")

    var rng = XorShift64(0x9E37_79B9_7F4A_7C15)
    var old = rng.fill_bytes(1000)
    var new = old.copy()
    var edit: List[UInt8] = [0x11, 0x22, 0x33, 0x44]
    var head = List[UInt8]()
    var tail = List[UInt8]()
    for i in range(300):
        head.append(new[i])
    for i in range(320, len(new)):
        tail.append(new[i])
    new = _concat(_concat(head, edit), tail)

    var d1 = diff_with_params(old, new, params)
    _expect_bytes(patch(old, d1), new, "chunked round trip")

    var d2 = List[UInt8]()
    diff_into(old, new, d2)
    _expect_bytes(patch(old, d2), new, "diff_into round trip")

    var d3 = List[UInt8]()
    diff_into_with_params(old, new, params, d3)
    _expect_bytes(d1, d3, "diff_into_with_params equals diff_with_params")

    # Manual Translator + Writer + diff_matches pipeline.
    var tr = Translator(old.copy(), new.copy(), Writer())
    for m in diff_matches(old, new, default_diff_params()):
        if not (m.copy_start() <= m.copy_end):
            raise Error("copy_start > copy_end")
        tr.translate(m)
    var manual = tr^.close()
    _expect_bytes(patch(old, manual), new, "manual pipeline")

    # Invalid Match bounds are rejected cleanly.
    var tr2 = Translator(_bytes("abcd"), _bytes("1234"), Writer())
    var bad = List[Match]()
    bad.append(Match(5, 0, 0, 0))
    bad.append(Match(3, 0, 2, 2))
    bad.append(Match(0, 3, 2, 5))
    bad.append(Match(0, 1, 2, 2))
    bad.append(Match(0, 0, 0, 5))
    for m in bad:
        _expect_msg(_translate_err(tr2, m), MSG_INVALID_MATCH, "invalid match")
    _ = tr2^.close()


def _diff_params_err(sort_partitions: Int, has_chunk: Bool, chunk: Int) -> String:
    try:
        _ = new_diff_params(sort_partitions, has_chunk, chunk)
        return ""
    except e:
        return String(e)


def test_rejects_bad_headers_truncations_and_varint_overflows() raises:
    var header = _header()
    for ln in range(HEADER_LEN):
        var prefix = List[UInt8]()
        for i in range(ln):
            prefix.append(header[i])
        _expect_msg(_patch_err(List[UInt8](), prefix), MSG_UNEXPECTED_EOF, "header truncation")
        _expect_msg(_reader_err(prefix, List[UInt8]()), MSG_UNEXPECTED_EOF, "reader header truncation")

    var bad_magic: List[UInt8] = [0x00, 0xB1, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00]
    _expect_msg(_patch_err(List[UInt8](), bad_magic), msg_wrong_magic(MAGIC, 0xB100), "bad magic")

    var bad_version: List[UInt8] = [0xDF, 0xB1, 0x00, 0x00, 0x01, 0x10, 0x00, 0x00]
    _expect_msg(_patch_err(List[UInt8](), bad_version), msg_wrong_version(VERSION, 0x1001), "bad version")

    # Exhaustive prefix truncation sweep across WIRE_VEC_1.
    var wire1 = _wire_vec_1()
    var old = _bytes("abcdef")
    for cut in range(len(wire1)):
        var prefix = List[UInt8]()
        for i in range(cut):
            prefix.append(wire1[i])
        if cut == 8:
            _expect_bytes(patch(old, prefix), List[UInt8](), "cut 8")
        elif cut == 16:
            _expect_bytes(patch(old, prefix), _bytes("abXd!"), "cut 16")
        else:
            _expect_msg(_patch_err(old, prefix), MSG_UNEXPECTED_EOF, "cut " + String(cut))

    # Mid-varint EOF in add_len, copy_len and seek.
    _expect_msg(_patch_err(_bytes("abcd"), _with_header([0x80])), MSG_UNEXPECTED_EOF, "mid add varint")
    _expect_msg(_patch_err(_bytes("abcd"), _with_header([0x00, 0x80])), MSG_UNEXPECTED_EOF, "mid copy varint")
    _expect_msg(
        _patch_err(_bytes("abcd"), _with_header([0x00, 0x00, 0xFF, 0xFF])), MSG_UNEXPECTED_EOF, "mid seek varint"
    )

    # Overflowed 10th byte (0x02 sets bit 64) and 11-byte unterminated varint.
    var overflow_10: List[UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x02]
    var overflow_11 = _filled(11, 0xFF)
    _expect_msg(_patch_err(_bytes("abcd"), _with_header(overflow_10)), MSG_VARINT_OVERFLOW, "overflow 10")
    _expect_msg(_patch_err(_bytes("abcd"), _with_header(overflow_11)), MSG_VARINT_OVERFLOW, "overflow 11")
    var copy_overflow = _concat([0x00], overflow_10)
    _expect_msg(_patch_err(_bytes("abcd"), _with_header(copy_overflow)), MSG_VARINT_OVERFLOW, "copy overflow")
    var seek_overflow = _concat([0x00, 0x00], overflow_10)
    _expect_msg(_patch_err(_bytes("abcd"), _with_header(seek_overflow)), MSG_VARINT_OVERFLOW, "seek overflow")


def test_rejects_negative_seek_out_of_bounds_and_bombs() raises:
    var abcd = _bytes("abcd")
    # Negative seek below 0 (seek = -1 -> 0x01, seek = i64::MIN).
    _expect_msg(_patch_err(abcd, _with_header([0x00, 0x00, 0x01])), MSG_SEEK_OUT_OF_BOUNDS, "seek -1")
    _expect_msg(
        _patch_err(abcd, _with_header([0x02, 0x00, 0x00, 0x00, 0x05])), MSG_SEEK_OUT_OF_BOUNDS, "seek -3 after add"
    )
    var seek_min = _concat([0x01, 0x00, 0x00], _i64_min_varint())
    _expect_msg(_patch_err(abcd, _with_header(seek_min)), MSG_SEEK_OUT_OF_BOUNDS, "seek i64 min")

    # Seek past end of old (old.len() == 4, seek = +5 -> 0x0A, and i64::MAX).
    _expect_msg(_patch_err(abcd, _with_header([0x00, 0x00, 0x0A])), MSG_SEEK_OUT_OF_BOUNDS, "seek +5")
    var seek_max = _concat([0x00, 0x00], _i64_max_varint())
    _expect_msg(_patch_err(abcd, _with_header(seek_max)), MSG_SEEK_OUT_OF_BOUNDS, "seek i64 max")

    # Seeking to exact EOF of old (+4 -> 0x08) is allowed when followed by add_len = 0.
    var exact_eof: List[UInt8] = [0x00, 0x00, 0x08, 0x00, 0x01, UInt8(ord("Z")), 0x00]
    _expect_bytes(patch(abcd, _with_header(exact_eof)), _bytes("Z"), "seek to exact eof")

    # add_len exceeding old.len().
    var oob: List[UInt8] = [0x05, 0, 0, 0, 0, 0, 0, 0]
    _expect_msg(_patch_err(abcd, _with_header(oob)), MSG_OLD_OUT_OF_BOUNDS, "add beyond old")

    # add_len = u64::MAX and copy_len = u64::MAX bombs.
    var add_bomb = _with_header(_u64_max_varint())
    _expect_msg(
        _patch_limit_err(abcd, add_bomb, 16), msg_output_exceeded(NO_LIMIT, 16), "add bomb limit"
    )
    var add_bomb_err = _patch_err(abcd, add_bomb)
    if add_bomb_err != MSG_OLD_OUT_OF_BOUNDS and not add_bomb_err.startswith("patched output ("):
        raise Error("add bomb unexpected: " + add_bomb_err)

    var copy_bomb_body = _concat([0x00], _u64_max_varint())
    _expect_msg(
        _patch_limit_err(abcd, _with_header(copy_bomb_body), 16),
        msg_output_exceeded(NO_LIMIT, 16),
        "copy bomb limit",
    )

    # Cumulative u64 overflow (1 + u64::MAX).
    var overflow_body = _concat([0x01, 0x00], _u64_max_varint())
    _expect_msg(
        _patch_err(abcd, _with_header(overflow_body)), msg_output_overflow(NO_LIMIT), "cumulative overflow"
    )

    # patch_into_with_limit preserves the caller's existing prefix on success and error.
    var wire1 = _wire_vec_1()
    var buf = _bytes("prefix:")
    var n = patch_into(_bytes("abcdef"), wire1, buf)
    if n != 7:
        raise Error("patch_into count " + String(n))
    _expect_bytes(buf, _bytes("prefix:abXd!ab"), "patch_into output")

    var err6 = ""
    try:
        _ = patch_into_with_limit(_bytes("abcdef"), wire1, buf, 6)
    except e:
        err6 = String(e)
    _expect_msg(err6, msg_output_exceeded(7, 6), "patch_into limit")
    _expect_bytes(buf, _bytes("prefix:abXd!ab"), "patch_into rollback")

    # SliceReader returns completed bytes first, defers the error to the next non-empty read,
    # and then enters the terminal failed state.
    var reader = SliceReader(wire1.copy(), _bytes("abcdef"), UInt64(4))
    var tmp = List[UInt8](length=8, fill=0)
    var empty = List[UInt8]()
    if reader.read(empty) != 0:
        raise Error("empty read")
    if reader.read(tmp) != 3:
        raise Error("first read count")
    _expect_bytes(_bytes("abX"), _slice(tmp, 0, 3), "first read bytes")
    if reader.bytes_written() != 3:
        raise Error("bytes_written 3")
    if reader.read(empty) != 0:
        raise Error("empty read 2")
    var deferred = ""
    try:
        _ = reader.read(tmp)
    except e:
        deferred = String(e)
    _expect_msg(deferred, msg_output_exceeded(5, 4), "deferred error")
    var failed1 = ""
    try:
        _ = reader.read(tmp)
    except e:
        failed1 = String(e)
    _expect_msg(failed1, "patch reader previously encountered a fatal error", "reader failed")
    var failed2 = ""
    try:
        _ = reader.read(empty)
    except e:
        failed2 = String(e)
    _expect_msg(failed2, "patch reader previously encountered a fatal error", "reader failed empty")


def test_translator_emits_initial_seek_for_nonzero_first_anchor() raises:
    var w = Writer()
    var tr = Translator(_bytes("ab"), _bytes("b"), w^)
    tr.translate(Match(1, 0, 1, 1))
    var encoded = tr^.close()
    _expect_bytes(encoded, _with_header([0x00, 0x00, 0x02, 0x01, 0x00, 0x00, 0x00]), "initial seek")
    _expect_bytes(patch(_bytes("ab"), encoded), _bytes("b"), "initial seek apply")

    # Nonzero first anchor followed by a backward-seeking second match.
    var tr2 = Translator(_bytes("abcdef"), _bytes("def!ab"), Writer())
    tr2.translate(Match(3, 0, 3, 4))
    tr2.translate(Match(0, 4, 2, 6))
    var multi = tr2^.close()
    _expect_bytes(patch(_bytes("abcdef"), multi), _bytes("def!ab"), "backward seek")

    # Zero first anchor emits no redundant leading seek-only control.
    var tr3 = Translator(_bytes("abcd"), _bytes("ab"), Writer())
    tr3.translate(Match(0, 0, 2, 2))
    var zero = tr3^.close()
    _expect_bytes(zero, _with_header([0x02, 0x00, 0x00, 0x00, 0x00]), "zero anchor")


def test_diff_handles_adversarial_near_tied_repetitive_inputs() raises:
    comptime N = 32_768
    var old = _filled(2 * N, 0)
    old[N - 1] = 1
    var new = _filled(N, 0)
    _ = _assert_roundtrip(old, new)

    var old2 = _filled(2 * N + 1, 0)
    old2[N - 1] = 1
    old2[2 * N] = 2
    var new2 = _filled(N + 1, 0)
    new2[N] = 3
    _ = _assert_roundtrip(old2, new2)

    var old3 = _filled(16_000, 0)
    var new3 = _filled(16_000, 0)
    for base in range(0, 16_000, 1000):
        old3[base + 999] = 1
        new3[base + 998] = 1
    _ = _assert_roundtrip(old3, new3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
