# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-base64/tests/rfc4648.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 4648 conformance, strict validation, and buffer-boundary tests.

Results are compared as strings: `ok:<comma-separated bytes>` or the DecodeError variant text
(see codec.mojo). usize lengths are checked against Int limits (2^63-1) instead of usize::MAX.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_base64.codec import (
    Engine,
    STANDARD,
    STANDARD_NO_PAD,
    URL_SAFE,
    URL_SAFE_NO_PAD,
    encoded_len,
    decoded_len_estimate,
)

comptime IMAX = 0x7FFF_FFFF_FFFF_FFFF
comptime STD_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
comptime URL_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"


def _fmt[o: ImmOrigin](bytes: Span[UInt8, o]) -> String:
    var s = String("ok:")
    for i in range(len(bytes)):
        if i > 0:
            s += ","
        s += String(Int(bytes[i]))
    return s


def _fmt(bytes: List[UInt8]) -> String:
    return _fmt(Span(bytes))


def _dec(e: Engine, input: String) -> String:
    try:
        return _fmt(e.decode(input.as_bytes()))
    except err:
        return String(err)


def _dec_l(e: Engine, input: List[UInt8]) -> String:
    try:
        return _fmt(e.decode(Span(input)))
    except err:
        return String(err)


def _ok_text(s: String) -> String:
    var bytes = _bl()
    for b in s.as_bytes():
        bytes.append(b)
    return _fmt(bytes)


def _ok_raw[o: ImmOrigin](vals: Span[UInt8, o]) -> String:
    return _fmt(vals)


def _ok_raw(vals: List[UInt8]) -> String:
    return _fmt(Span(vals))


def _lst(vals: List[UInt8]) -> List[UInt8]:
    return vals.copy()


def _bytes_of(s: String) -> List[UInt8]:
    var out = _bl()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _enc_l[o: ImmOrigin](e: Engine, input: Span[UInt8, o]) -> String:
    return e.encode(input)


def _enc_l(e: Engine, input: List[UInt8]) -> String:
    return e.encode(Span(input))


def _all_engines() -> List[Tuple[Engine, String, Bool]]:
    return [
        (STANDARD, STD_ALPHABET, True),
        (STANDARD_NO_PAD, STD_ALPHABET, False),
        (URL_SAFE, URL_ALPHABET, True),
        (URL_SAFE_NO_PAD, URL_ALPHABET, False),
    ]


def _symbol(alphabet: String, idx: Int) -> UInt8:
    return alphabet.as_bytes()[idx]


def _bl(*vals: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(v)
    return out^


def _raw_text[o: ImmOrigin](bytes: Span[UInt8, o]) -> String:
    var s = String()
    for b in bytes:
        s += chr(Int(b))
    return s


def _raw_text(bytes: List[UInt8]) -> String:
    return _raw_text(Span(bytes))


def test_rfc4648_section10_vectors_all_engines() raises:
    var vectors = [
        ("", "", ""),
        ("f", "Zg==", "Zg"),
        ("fo", "Zm8=", "Zm8"),
        ("foo", "Zm9v", "Zm9v"),
        ("foob", "Zm9vYg==", "Zm9vYg"),
        ("fooba", "Zm9vYmE=", "Zm9vYmE"),
        ("foobar", "Zm9vYmFy", "Zm9vYmFy"),
    ]
    for ea in _all_engines():
        var engine = ea[0]
        var padded = ea[2]
        for v in vectors:
            var raw = v[0]
            var expected = v[1] if padded else v[2]
            assert_equal(engine.encoded_len(raw.byte_length()).value(), expected.byte_length())
            assert_equal(engine.encode(raw.as_bytes()), expected)

            var appended = String("prefix:")
            engine.encode_string(raw.as_bytes(), appended)
            assert_equal(appended, String("prefix:") + expected)

            var slice_buf = List[UInt8](length=expected.byte_length() + 2, fill=0xAA)
            var written = engine.encode_slice(raw.as_bytes(), slice_buf)
            assert_equal(written, expected.byte_length())
            assert_equal(_raw_text(slice_buf[0:written]), expected)
            assert_equal(slice_buf[written], 0xAA)
            assert_equal(slice_buf[written + 1], 0xAA)

            assert_true(engine.decoded_len_estimate(expected.byte_length()) >= raw.byte_length())
            assert_equal(_dec(engine, expected), _ok_text(raw))

            var out_vec = _bl()
            out_vec.append(0x55)
            engine.decode_vec(expected.as_bytes(), out_vec)
            assert_equal(out_vec[0], 0x55)
            assert_equal(_raw_text(out_vec[1:]), raw)

            var dec_buf = List[UInt8](length=raw.byte_length() + 2, fill=0xCC)
            var dec_written = engine.decode_slice(expected.as_bytes(), dec_buf)
            assert_equal(dec_written, raw.byte_length())
            assert_equal(_raw_text(dec_buf[0:dec_written]), raw)
            assert_equal(dec_buf[dec_written], 0xCC)
            assert_equal(dec_buf[dec_written + 1], 0xCC)


def test_standard_and_url_safe_alphabets_differ_on_62_and_63() raises:
    # (raw, std_padded, std_nopad, url_padded, url_nopad)
    var cases = [
        (_bl(0xFB, 0xEF, 0xBE), "++++", "++++", "----", "----"),
        (_bl(0xFF, 0xFF, 0xFF), "////", "////", "____", "____"),
        (_bl(0xFB, 0xFF), "+/8=", "+/8", "-_8=", "-_8"),
        (_bl(0xFF, 0xEF), "/+8=", "/+8", "_-8=", "_-8"),
        (_bl(0xFB), "+w==", "+w", "-w==", "-w"),
    ]
    for c in cases:
        var raw = c[0].copy()
        assert_equal(STANDARD.encode(Span(raw)), c[1])
        assert_equal(STANDARD_NO_PAD.encode(Span(raw)), c[2])
        assert_equal(URL_SAFE.encode(Span(raw)), c[3])
        assert_equal(URL_SAFE_NO_PAD.encode(Span(raw)), c[4])

        assert_equal(_dec(STANDARD, c[1]), _ok_raw(raw))
        assert_equal(_dec(STANDARD_NO_PAD, c[2]), _ok_raw(raw))
        assert_equal(_dec(URL_SAFE, c[3]), _ok_raw(raw))
        assert_equal(_dec(URL_SAFE_NO_PAD, c[4]), _ok_raw(raw))

    assert_equal(_dec(STANDARD, "----"), "InvalidByte(0,45)")
    assert_equal(_dec(STANDARD, "____"), "InvalidByte(0,95)")
    assert_equal(_dec(STANDARD_NO_PAD, "AA-_"), "InvalidByte(2,45)")
    assert_equal(_dec(URL_SAFE, "++++"), "InvalidByte(0,43)")
    assert_equal(_dec(URL_SAFE, "////"), "InvalidByte(0,47)")
    assert_equal(_dec(URL_SAFE_NO_PAD, "AA+/"), "InvalidByte(2,43)")


def test_rejects_non_canonical_trailing_bits_exhaustively() raises:
    for ea in _all_engines():
        var engine = ea[0]
        var alphabet = ea[1]
        var padded = ea[2]
        for idx in range(64):
            var sym = _symbol(alphabet, idx)
            var sym_text = String(chr(Int(sym)))

            # 2-symbol tail: low 4 bits must be zero.
            var two = "A" + sym_text
            if padded:
                two += "=="
            if (idx & 0x0F) == 0:
                assert_equal(_dec(engine, two), "ok:" + String(idx >> 4))
            else:
                assert_equal(_dec(engine, two), "InvalidLastSymbol(1," + String(Int(sym)) + ")")

            # Same 2-symbol tail after one full quad checks offset accounting.
            var two_prefixed = "AAAA" + two
            if (idx & 0x0F) != 0:
                assert_equal(
                    _dec(engine, two_prefixed), "InvalidLastSymbol(5," + String(Int(sym)) + ")"
                )

            # 3-symbol tail: low 2 bits must be zero.
            var three = "AA" + sym_text
            if padded:
                three += "="
            if (idx & 0x03) == 0:
                assert_equal(_dec(engine, three), "ok:0," + String(idx >> 2))
            else:
                assert_equal(_dec(engine, three), "InvalidLastSymbol(2," + String(Int(sym)) + ")")

            var three_prefixed = "AAAA" + three
            if (idx & 0x03) != 0:
                assert_equal(
                    _dec(engine, three_prefixed), "InvalidLastSymbol(6," + String(Int(sym)) + ")"
                )


def test_rejects_bad_padding_and_invalid_lengths() raises:
    for engine in [STANDARD, URL_SAFE]:
        for bad_pad in ["Zg", "Zm8", "Zg=", "Zg===", "Zg====", "Zm9v=", "Zm9v==", "=", "==", "==="]:
            assert_equal(_dec(engine, bad_pad), "InvalidPadding")
        assert_equal(_dec(engine, "=AAA"), "InvalidByte(0,61)")
        assert_equal(_dec(engine, "A=AA"), "InvalidByte(1,61)")
        assert_equal(_dec(engine, "AA=A"), "InvalidByte(2,61)")
        assert_equal(_dec(engine, "A==="), "InvalidByte(1,61)")
        assert_equal(_dec(engine, "===="), "InvalidByte(0,61)")
        assert_equal(_dec(engine, "AAAA===="), "InvalidByte(4,61)")
        assert_equal(_dec(engine, "Zg==Zg=="), "InvalidByte(2,61)")
        assert_equal(_dec(engine, "Zm8=Zg=="), "InvalidByte(3,61)")
        assert_equal(_dec(engine, "AA=!"), "InvalidByte(2,61)")
        assert_equal(_dec(engine, "!A=="), "InvalidByte(0,33)")
        assert_equal(_dec(engine, "A!=="), "InvalidByte(1,33)")
        assert_equal(_dec(engine, "AA!="), "InvalidByte(2,33)")
        assert_equal(_dec(engine, "AAA!"), "InvalidByte(3,33)")
        assert_equal(_dec(engine, "A"), "InvalidLength(1)")
        assert_equal(_dec(engine, "AAAAA"), "InvalidLength(5)")

    for engine in [STANDARD_NO_PAD, URL_SAFE_NO_PAD]:
        for bad_pad in ["Zg==", "Zg=", "Zm8=", "=", "==", "Zm9v="]:
            assert_equal(_dec(engine, bad_pad), "InvalidPadding")
        assert_equal(_dec(engine, "=AAA"), "InvalidByte(0,61)")
        assert_equal(_dec(engine, "Zg==Zg"), "InvalidByte(2,61)")
        assert_equal(_dec(engine, "A"), "InvalidLength(1)")
        assert_equal(_dec(engine, "AAAAA"), "InvalidLength(5)")


def test_rejects_whitespace_everywhere() raises:
    var whitespaces: List[UInt8] = [32, 9, 10, 13, 11, 12]
    for ea in _all_engines():
        var engine = ea[0]
        var base = "Zg==" if ea[2] else "Zg"
        for ws in whitespaces:
            var ws_text = String(chr(Int(ws)))
            assert_true(_dec(engine, ws_text + base).startswith("Invalid"))
            assert_true(_dec(engine, base + ws_text).startswith("Invalid"))
            assert_equal(_dec(engine, "A" + ws_text + "AA"), "InvalidByte(1," + String(Int(ws)) + ")")


def test_rejects_every_non_alphabet_byte() raises:
    for ea in _all_engines():
        var engine = ea[0]
        var alphabet = ea[1]
        var padded = ea[2]
        for byte in range(256):
            var input = _bl(65, 65, 65, UInt8(byte))
            var res = _dec_l(engine, input)
            var in_alpha = False
            for i in range(64):
                if Int(alphabet.as_bytes()[i]) == byte:
                    in_alpha = True
            if in_alpha or (padded and byte == 61):
                assert_true(res.startswith("ok:"))
            elif not padded and byte == 61:
                assert_equal(res, "InvalidPadding")
            else:
                assert_equal(res, "InvalidByte(3," + String(byte) + ")")


def test_round_trips_all_256_bytes_and_multi_chunk_inputs() raises:
    var all_bytes = _bl()
    for i in range(256):
        all_bytes.append(UInt8(i))
    var large = _bl()
    for i in range(2050):
        large.append(UInt8((i * 131 + 17) & 0xFF))

    for ea in _all_engines():
        var engine = ea[0]
        var padded = ea[2]
        for b in range(256):
            var one = _bl(UInt8(b))
            var enc = _enc_l(engine, one)
            assert_equal(_dec(engine, enc), _ok_raw(one))

        var enc_all = _enc_l(engine, all_bytes)
        assert_equal(enc_all.byte_length(), 344 if padded else 342)
        assert_equal(_dec(engine, enc_all), _ok_raw(all_bytes))

        for n in range(65):
            var sl = all_bytes[0:n]
            var enc2 = _enc_l(engine, sl)
            assert_equal(_dec(engine, enc2), _ok_raw(sl))

        var lens: List[Int] = [767, 768, 769, 770, 1536, 2050]
        for n in lens:
            var sl = large[0:n]
            var enc3 = _enc_l(engine, sl)
            var enc_str = String()
            engine.encode_string(Span(sl), enc_str)
            assert_equal(enc3, enc_str)

            var enc_buf = List[UInt8](length=enc3.byte_length(), fill=0)
            assert_equal(engine.encode_slice(Span(sl), enc_buf), enc3.byte_length())
            assert_equal(_raw_text(enc_buf), enc3)

            assert_equal(_dec(engine, enc3), _ok_raw(sl))

            var dec_vec = _bl()
            engine.decode_vec(enc3.as_bytes(), dec_vec)
            assert_equal(_raw_text(dec_vec), _raw_text(sl))

            var dec_buf = List[UInt8](length=n, fill=0)
            assert_equal(engine.decode_slice(enc3.as_bytes(), dec_buf), n)
            assert_equal(_raw_text(dec_buf), _raw_text(sl))


def test_decode_vec_preserves_existing_prefix_on_error() raises:
    for ea in _all_engines():
        var engine = ea[0]
        for bad in ["AAAA!!!!", "A", "AAAA=", "AB=="]:
            var buf = _bl(1, 2, 3)
            var failed = False
            try:
                engine.decode_vec(bad.as_bytes(), buf)
            except:
                failed = True
            assert_true(failed)
            assert_equal(_fmt(buf), "ok:1,2,3")


def test_slice_too_small_errors() raises:
    var raw = "01234567"
    for ea in _all_engines():
        var engine = ea[0]
        for n in range(raw.byte_length() + 1):
            var input = raw[byte=0:n]
            var enc = engine.encode(input.as_bytes())
            for cap in range(enc.byte_length()):
                var out = List[UInt8](length=cap, fill=0)
                var failed = False
                try:
                    _ = engine.encode_slice(input.as_bytes(), out)
                except err:
                    failed = String(err) == "OutputSliceTooSmall"
                assert_true(failed)
            var exact_enc = List[UInt8](length=enc.byte_length(), fill=0)
            assert_equal(engine.encode_slice(input.as_bytes(), exact_enc), enc.byte_length())
            assert_equal(_raw_text(exact_enc), enc)

            for cap in range(n):
                var out = List[UInt8](length=cap, fill=0)
                var failed = False
                try:
                    _ = engine.decode_slice(enc.as_bytes(), out)
                except err:
                    failed = String(err) == "OutputSliceTooSmall"
                assert_true(failed)
            var exact_dec = List[UInt8](length=n, fill=0)
            assert_equal(engine.decode_slice(enc.as_bytes(), exact_dec), n)
            assert_equal(_raw_text(exact_dec), input)


def test_length_helpers_and_overflow_bounds() raises:
    assert_equal(encoded_len(0, True).value(), 0)
    assert_equal(encoded_len(0, False).value(), 0)
    assert_equal(encoded_len(1, True).value(), 4)
    assert_equal(encoded_len(1, False).value(), 2)
    assert_equal(encoded_len(2, True).value(), 4)
    assert_equal(encoded_len(2, False).value(), 3)
    assert_equal(encoded_len(3, True).value(), 4)
    assert_equal(encoded_len(3, False).value(), 4)
    assert_equal(encoded_len(4, True).value(), 8)
    assert_equal(encoded_len(4, False).value(), 6)

    # Int-range analogue of the usize::MAX bounds in the Rust test.
    var max_aligned = (IMAX // 4) * 3
    assert_equal(encoded_len(max_aligned, True).value(), IMAX - 3)
    assert_equal(encoded_len(max_aligned, False).value(), IMAX - 3)
    assert_false(Bool(encoded_len(max_aligned + 1, True)))
    assert_equal(encoded_len(max_aligned + 1, False).value(), IMAX - 1)
    assert_false(Bool(encoded_len(max_aligned + 2, True)))
    assert_equal(encoded_len(max_aligned + 2, False).value(), IMAX)
    assert_false(Bool(encoded_len(max_aligned + 3, True)))
    assert_false(Bool(encoded_len(max_aligned + 3, False)))
    assert_false(Bool(encoded_len(IMAX, True)))
    assert_false(Bool(encoded_len(IMAX, False)))

    assert_equal(decoded_len_estimate(0), 0)
    assert_equal(decoded_len_estimate(1), 1)
    assert_equal(decoded_len_estimate(2), 1)
    assert_equal(decoded_len_estimate(3), 2)
    assert_equal(decoded_len_estimate(4), 3)
    assert_true(decoded_len_estimate(IMAX) < IMAX)


def test_engine_equality_is_per_configuration() raises:
    var engines: List[Engine] = [STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD]
    for i in range(len(engines)):
        for j in range(len(engines)):
            assert_equal(engines[i] == engines[j], i == j)


def test_caller_as_ref_and_error_traits() raises:
    var key = List[UInt8](length=32, fill=0x42)
    var encoded_arr = _enc_l(STANDARD, key)
    assert_equal(_dec(STANDARD, encoded_arr), _ok_raw(key))
    assert_equal(String(Error("InvalidPadding")), "InvalidPadding")


def test_round_trips_across_stack_chunk_and_unroll_boundaries() raises:
    var data = _bl()
    for i in range(520):
        data.append(UInt8((i * 197 + 53) & 0xFF))
    var extra_lens: List[Int] = [383, 384, 385, 511, 512, 513]
    var lens = List[Int]()
    for n in range(271):
        lens.append(n)
    for n in extra_lens:
        lens.append(n)

    for ea in _all_engines():
        var engine = ea[0]
        for n in lens:
            var sl = data[0:n]
            var enc = _enc_l(engine, sl)
            assert_equal(engine.encoded_len(n).value(), enc.byte_length())

            var enc_str = String("p:")
            engine.encode_string(Span(sl), enc_str)
            assert_equal(enc_str[byte=0:2], "p:")
            assert_equal(enc_str[byte=2:], enc)

            var enc_buf = List[UInt8](length=enc.byte_length() + 3, fill=0xA5)
            assert_equal(engine.encode_slice(Span(sl), enc_buf), enc.byte_length())
            assert_equal(_raw_text(enc_buf[0:enc.byte_length()]), enc)
            assert_equal(enc_buf[enc.byte_length()], 0xA5)
            assert_equal(enc_buf[enc.byte_length() + 1], 0xA5)
            assert_equal(enc_buf[enc.byte_length() + 2], 0xA5)

            assert_equal(_dec(engine, enc), _ok_raw(sl))

            var dec_vec = _bl(0x11, 0x22)
            engine.decode_vec(enc.as_bytes(), dec_vec)
            assert_equal(dec_vec[0], 0x11)
            assert_equal(dec_vec[1], 0x22)
            assert_equal(_raw_text(dec_vec[2:]), _raw_text(sl))

            var dec_buf = List[UInt8](length=n + 3, fill=0x5A)
            assert_equal(engine.decode_slice(enc.as_bytes(), dec_buf), n)
            assert_equal(_raw_text(dec_buf[0:n]), _raw_text(sl))
            assert_equal(dec_buf[n], 0x5A)
            assert_equal(dec_buf[n + 1], 0x5A)
            assert_equal(dec_buf[n + 2], 0x5A)


def _ch(alphabet: String, i: Int) -> String:
    return String(chr(Int(alphabet.as_bytes()[i])))


def test_exhaustive_12_bit_pair_lut_and_decode_lanes() raises:
    for ea in _all_engines():
        var engine = ea[0]
        var alphabet = ea[1]
        var padded = ea[2]
        var zero = _ch(alphabet, 0)
        for pair in range(4096):
            var e0 = _ch(alphabet, pair >> 6)
            var e1 = _ch(alphabet, pair & 0x3F)
            var hi0 = UInt8(pair >> 4)
            var hi1 = UInt8((pair & 0x0F) << 4)
            var lo1 = UInt8(pair >> 8)
            var lo2 = UInt8(pair & 0xFF)

            # p0 (bytes 0..2) and p3 (bytes 6..8) of the 6->8 fast loop.
            var raw_outer = _bl(hi0, hi1, 0, 0, lo1, lo2)
            var enc_outer = _enc_l(engine, raw_outer)
            assert_equal(enc_outer, e0 + e1 + zero + zero + zero + zero + e0 + e1)
            assert_equal(_dec(engine, enc_outer), _ok_raw(raw_outer))

            # p1 (bytes 2..4) and p2 (bytes 4..6) of the 6->8 fast loop.
            var raw_inner = _bl(0, lo1, lo2, hi0, hi1, 0)
            var enc_inner = _enc_l(engine, raw_inner)
            assert_equal(enc_inner, zero + zero + e0 + e1 + e0 + e1 + zero + zero)
            assert_equal(_dec(engine, enc_inner), _ok_raw(raw_inner))

            # Trailing 3->4 single-triple path.
            var raw_triple = _bl(hi0, hi1, 0)
            var enc_triple = _enc_l(engine, raw_triple)
            assert_equal(enc_triple, e0 + e1 + zero + zero)
            assert_equal(_dec(engine, enc_triple), _ok_raw(raw_triple))

        # Exact 1-byte remainder encoding for all 256 bytes.
        for b0 in range(256):
            var c0 = _ch(alphabet, b0 >> 2)
            var c1 = _ch(alphabet, (b0 & 0x03) << 4)
            var expected = c0 + c1 + ("==" if padded else "")
            var one = _bl(UInt8(b0))
            var enc = _enc_l(engine, one)
            assert_equal(enc, expected)
            assert_equal(_dec(engine, enc), _ok_raw(one))

        # Exact 2-byte remainder encoding across sampled b0 and all b1 values.
        for b0 in range(0, 256, 17):
            for b1 in range(256):
                var c0 = _ch(alphabet, b0 >> 2)
                var c1 = _ch(alphabet, ((b0 & 0x03) << 4) | (b1 >> 4))
                var c2 = _ch(alphabet, (b1 & 0x0F) << 2)
                var expected = c0 + c1 + c2 + ("=" if padded else "")
                var two = _bl(UInt8(b0), UInt8(b1))
                var enc = _enc_l(engine, two)
                assert_equal(enc, expected)
                assert_equal(_dec(engine, enc), _ok_raw(two))

        # Byte validation across all 8 lanes of the 2-quad fast loop.
        for lane in range(8):
            for byte in range(256):
                var input = List[UInt8](length=8, fill=65)
                input[lane] = UInt8(byte)
                var res = _dec_l(engine, input)
                var in_alpha = False
                for i in range(64):
                    if Int(alphabet.as_bytes()[i]) == byte:
                        in_alpha = True
                if in_alpha or (padded and lane == 7 and byte == 61):
                    assert_true(res.startswith("ok:"))
                elif not padded and lane == 7 and byte == 61:
                    assert_equal(res, "InvalidPadding")
                else:
                    assert_equal(res, "InvalidByte(" + String(lane) + "," + String(byte) + ")")


def test_rejects_invalid_bytes_and_tails_across_chunk_boundaries() raises:
    var prefix = _bl(0xDE, 0xAD)
    var offsets: List[Int] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 252, 253, 254, 255, 256, 257, 258, 259, 260, 261, 262, 263, 264, 265, 266, 267, 268, 269, 270]
    var bads: List[UInt8] = [33, 61, 32, 10, 0x80, 0xFF]
    for ea in _all_engines():
        var engine = ea[0]
        var padded = ea[2]
        for pos in offsets:
            for bad in bads:
                var input = List[UInt8](length=272, fill=65)
                input[pos] = bad
                var want = "InvalidByte(" + String(pos) + "," + String(Int(bad)) + ")"
                assert_equal(_dec_l(engine, input), want)

                var out_vec = prefix.copy()
                var failed = False
                try:
                    engine.decode_vec(Span(input), out_vec)
                except err:
                    failed = String(err) == want
                assert_true(failed)
                assert_equal(_fmt(out_vec), _fmt(prefix))

                var out_slice = List[UInt8](length=204, fill=0)
                failed = False
                try:
                    _ = engine.decode_slice(Span(input), out_slice)
                except err:
                    failed = String(err) == want
                assert_true(failed)

        # Trailing single-quad path (256 + 8 + 4 = 268) and last-byte errors.
        for bad in [UInt8(33), 32, 0x80, 0xFF]:
            for pos in range(264, 268):
                var input = List[UInt8](length=268, fill=65)
                input[pos] = bad
                assert_equal(_dec_l(engine, input), "InvalidByte(" + String(pos) + "," + String(Int(bad)) + ")")
            var input272 = List[UInt8](length=272, fill=65)
            input272[271] = bad
            assert_equal(_dec_l(engine, input272), "InvalidByte(271," + String(Int(bad)) + ")")

        # Invalid padding and mixed-padding edge cases.
        assert_equal(_dec(engine, "AB=C"), "InvalidByte(2,61)")
        if padded:
            assert_equal(_dec(engine, "A=B="), "InvalidByte(1,61)")
        else:
            assert_equal(_dec(engine, "A=B="), "InvalidPadding")

        # Non-canonical trailing bits and invalid-byte precedence past 256 + 8 and 256 + 12 bytes.
        for base_len in [264, 268]:
            var pre = "A" * base_len
            var two_nc = pre + ("AB==" if padded else "AB")
            assert_equal(_dec(engine, two_nc), "InvalidLastSymbol(" + String(base_len + 1) + ",66)")
            var rollback = prefix.copy()
            var failed = False
            try:
                engine.decode_vec(two_nc.as_bytes(), rollback)
            except err:
                failed = String(err) == "InvalidLastSymbol(" + String(base_len + 1) + ",66)"
            assert_true(failed)
            assert_equal(_fmt(rollback), _fmt(prefix))

            var three_nc = pre + ("AAB=" if padded else "AAB")
            assert_equal(_dec(engine, three_nc), "InvalidLastSymbol(" + String(base_len + 2) + ",66)")

            # Invalid byte precedes non-canonical trailing bits in the same tail.
            var two_bad = pre + ("!B==" if padded else "!B")
            assert_equal(_dec(engine, two_bad), "InvalidByte(" + String(base_len) + ",33)")
            var three_bad = pre + ("A!B=" if padded else "A!B")
            assert_equal(_dec(engine, three_bad), "InvalidByte(" + String(base_len + 1) + ",33)")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
