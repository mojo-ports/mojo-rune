# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/decode_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Edge-case tests for string and signature decoding and single-pass message header parsing.

Deviations: the Rust SWAR-vs-scalar parity test compares the scalar scan with itself (the Mojo scan
has no SWAR path). The `collect_child_nodes` test (server.rs) is not ported with this file: it needs
the object server module, which is ported separately (see the step 122 report)."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_dbus.names import Signature, ObjectPath, bytes_of, string_from_bytes
from rune_dbus.decode import Decoder, first_non_ascii_or_nul
from rune_dbus.encode import Encoder
from rune_dbus.value import Value
from rune_dbus.message import Message, MessageType, FLAG_NONE, FLAG_NO_AUTO_START, FLAG_NO_REPLY_EXPECTED, parse_header_checked, parse_fixed_header, parse_header_with_fixed


def dec_of(bytes: List[UInt8], big_endian: Bool) -> Decoder:
    return Decoder(bytes.copy(), big_endian, List[Int32]())


def u8s(s: String) -> List[UInt8]:
    return bytes_of(s)


def cat(parts: List[List[UInt8]]) -> List[UInt8]:
    var out = List[UInt8]()
    for p in parts:
        out.extend(p.copy())
    return out^


def wire_string(bytes: List[UInt8], trailing_nul: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    var n = UInt32(len(bytes))
    out.append(UInt8(n & 0xFF))
    out.append(UInt8((n >> 8) & 0xFF))
    out.append(UInt8((n >> 16) & 0xFF))
    out.append(UInt8((n >> 24) & 0xFF))
    out.extend(bytes.copy())
    out.append(trailing_nul)
    return out^


def wire_signature(bytes: List[UInt8], trailing_nul: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(len(bytes)))
    out.extend(bytes.copy())
    out.append(trailing_nul)
    return out^


def build_frame(
    big_endian: Bool, msg_type: UInt8, flags: UInt8, serial: UInt32, body: List[UInt8],
    codes: List[UInt8], vals: List[Value],
) raises -> List[UInt8]:
    var enc = Encoder()
    enc.big_endian = big_endian
    enc.write_u8(UInt8(ord("B")) if big_endian else UInt8(ord("l")))
    enc.write_u8(msg_type)
    enc.write_u8(flags)
    enc.write_u8(1)
    enc.write_u32(UInt32(len(body)))
    enc.write_u32(serial)
    var pos = enc.begin_array(8)
    for k in range(len(codes)):
        enc.begin_struct()
        enc.write_u8(codes[k])
        enc.encode_variant(vals[k])
        enc.end_struct()
    enc.end_array(pos[0], pos[1])
    enc.align(8)
    var out = enc.as_bytes()
    out.extend(body.copy())
    return out^


def raw_single_field_frame(fields: List[UInt8]) -> List[UInt8]:
    var raw = List[UInt8]()
    raw.extend([UInt8(ord("l")), 4, 0, 1])
    raw.extend([0, 0, 0, 0])
    raw.extend([1, 0, 0, 0])
    var n = UInt32(len(fields))
    raw.append(UInt8(n & 0xFF))
    raw.append(UInt8((n >> 8) & 0xFF))
    raw.append(UInt8((n >> 16) & 0xFF))
    raw.append(UInt8((n >> 24) & 0xFF))
    raw.extend(fields.copy())
    while len(raw) % 8 != 0:
        raw.append(0)
    return raw^


def decode_wire(raw: List[UInt8]) raises -> Message:
    return Message.from_wire(raw, List[Int32]())


def fails(raw: List[UInt8]) -> Bool:
    try:
        _ = decode_wire(raw)
        return False
    except:
        return True


def fails_hdr(raw: List[UInt8]) -> Bool:
    try:
        _ = parse_header_checked(raw)
        return False
    except:
        return True


def err_text_of_str(raw: List[UInt8]) -> String:
    var dec = dec_of(raw, False)
    try:
        _ = dec.read_str()
        return ""
    except e:
        return String(e)


def test_swar_first_non_ascii_or_nul_matches_scalar_all_bytes_and_alignments() raises:
    var empty = List[UInt8]()
    assert_equal(first_non_ascii_or_nul(empty), 0)
    for n in [1, 7, 8, 9, 15, 16, 17, 24, 31, 32, 33, 40, 48, 63, 64]:
        var buf = List[UInt8]()
        for _ in range(n):
            buf.append(UInt8(ord("a")))
        assert_equal(first_non_ascii_or_nul(buf), n)
        for pos in range(min(n, 16)):
            for byte in range(256):
                buf[pos] = UInt8(byte)
                assert_equal(first_non_ascii_or_nul(buf), _scalar_first(buf))
            buf[pos] = UInt8(ord("a"))


def _scalar_first(buf: List[UInt8]) -> Int:
    for i in range(len(buf)):
        if buf[i] == 0 or buf[i] >= 0x80:
            return i
    return len(buf)


def test_read_str_and_object_path_preserve_nul_utf8_and_terminator_checks() raises:
    var good = List[String]()
    good.append("")
    good.append("short")
    good.append("0123456789abcdef")
    good.append("caf\u00e9")
    good.append("\u65e5\u672c\u8a9e")
    good.append("ascii_prefix_past_first_word_\U0001F980_end")
    for expected in good:
        var raw = wire_string(bytes_of(expected), 0)
        var dec = dec_of(raw, False)
        assert_equal(dec.read_str(), expected)
        assert_equal(dec.remaining(), 0)

    var nul_cases = List[List[UInt8]]()
    nul_cases.append(bytes_list2([0]))
    nul_cases.append(u8s("abc") + bytes_list2([0]) + u8s("def"))
    nul_cases.append(u8s("01234567") + bytes_list2([0]) + u8s("tail"))
    for c in nul_cases:
        assert_equal(err_text_of_str(wire_string(c, 0)), "D-Bus protocol error: D-Bus string contains interior NUL byte")

    var bad_utf8 = List[List[UInt8]]()
    bad_utf8.append(bytes_list2([0xFF]))
    bad_utf8.append(bytes_list2([0xC3, 0x28]))
    for c in bad_utf8:
        assert_true(err_text_of_str(wire_string(c, 0)).find("invalid UTF-8 in D-Bus string").value() >= 0)

    assert_equal(err_text_of_str(wire_string(u8s("01234567"), 1)), "D-Bus protocol error: D-Bus string missing trailing NUL byte")

    var valid_path = wire_string(u8s("/org/a11y/atspi/accessible/root"), 0)
    var dp = dec_of(valid_path, False)
    assert_equal(dp.read_object_path().as_str(), "/org/a11y/atspi/accessible/root")
    var bad_path = wire_string(u8s("/org/bad/"), 0)
    var dbad = dec_of(bad_path, False)
    var raised = False
    try:
        _ = dbad.read_object_path()
    except:
        raised = True
    assert_true(raised)


def bytes_list2(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def test_read_signature_str_validates_single_compound_and_malformed_inputs() raises:
    var good = List[String]()
    good.extend(["", "y", "b", "n", "q", "i", "u", "x", "t", "d", "s", "o", "g", "h", "v", "as", "a{sv}", "(ssua{sv})", "yyyyyyyyy"])
    for expected in good:
        var raw = wire_signature(bytes_of(expected), 0)
        var dec = dec_of(raw, False)
        assert_equal(dec.read_signature_str(), expected)
        assert_equal(dec.remaining(), 0)

    var invalid = List[String]()
    invalid.extend(["a", "(", ")", "{", "}", "z", "s\u0000u", "()", "a{vs}"])
    for s in invalid:
        var raw = wire_signature(bytes_of(s), 0)
        var dec = dec_of(raw, False)
        var raised = False
        try:
            _ = dec.read_signature_str()
        except:
            raised = True
        assert_true(raised)

    var raised = False
    try:
        var d80 = dec_of(wire_signature(bytes_list2([0x80]), 0), False)
        _ = d80.read_signature_str()
    except:
        raised = True
    assert_true(raised)

    raised = False
    try:
        var d = dec_of(wire_signature(u8s("s"), UInt8(ord("!"))), False)
        _ = d.read_signature_str()
    except e:
        raised = True
        assert_true(String(e).find("missing trailing NUL").value() >= 0)
    assert_true(raised)

    # Single complete type required: empty and two-type signatures fail variant checks.
    raised = False
    try:
        var d = dec_of(wire_signature(u8s("us"), 0), False)
        _ = d.read_value()
    except:
        raised = True
    assert_true(raised)


def test_single_pass_header_decodes_all_nine_fields_and_round_trips_both_endians() raises:
    for big_endian in [False, True]:
        var body = List[UInt8]()
        if big_endian:
            body.extend(bytes_list2([0x11, 0x22, 0x33, 0x44]))
        else:
            body.extend(bytes_list2([0x44, 0x33, 0x22, 0x11]))
        var flags = FLAG_NO_AUTO_START | FLAG_NO_REPLY_EXPECTED

        var codes = List[UInt8]()
        var vals = List[Value]()
        codes.extend(bytes_list2([1, 2, 3, 4, 5, 6, 7, 8, 9]))
        vals.append(Value.of_object_path("/org/example/Obj"))
        vals.append(Value.of_str("org.example.Iface"))
        vals.append(Value.of_str("DoWork"))
        vals.append(Value.of_str("org.example.Error.None"))
        vals.append(Value.of_u32(7))
        vals.append(Value.of_str("org.example.Dest"))
        vals.append(Value.of_str(":1.99"))
        vals.append(Value.of_signature("u"))
        vals.append(Value.of_u32(3))

        var raw_fds = build_frame(big_endian, 1, flags, 42, body, codes, vals)
        var hdr3 = parse_header_checked(raw_fds)
        assert_equal(hdr3.big_endian, big_endian)
        assert_equal(Int(hdr3.header.unix_fds), 3)
        var fds_failed = False
        try:
            _ = decode_wire(raw_fds)
        except:
            fds_failed = True
        assert_true(fds_failed)

        vals[8] = Value.of_u32(0)
        var raw = build_frame(big_endian, 1, flags, 42, body, codes, vals)
        var msg = decode_wire(raw)
        var prefix = List[UInt8]()
        for k in range(16):
            prefix.append(raw[k])
        var fixed = parse_fixed_header(prefix)
        assert_equal(fixed.total_len, len(raw))
        var ph = parse_header_with_fixed(raw, fixed)
        assert_true(ph.header.path.value() == "/org/example/Obj")
        assert_equal(Int(msg.header.serial), 42)
        assert_true(msg.header.msg_type == MessageType.MethodCall)
        assert_equal(msg.header.path.value(), "/org/example/Obj")
        assert_equal(msg.header.interface.value(), "org.example.Iface")
        assert_equal(msg.header.member.value(), "DoWork")
        assert_equal(msg.header.error_name.value(), "org.example.Error.None")
        assert_equal(Int(msg.header.reply_serial.value()), 7)
        assert_equal(msg.header.destination.value(), "org.example.Dest")
        assert_equal(msg.header.sender.value(), ":1.99")
        assert_equal(msg.header.signature, "u")
        assert_equal(Int(msg.header.unix_fds), 0)
        var got = msg.decode_body_as("u")
        assert_equal(Int(got[0].as_u32().value()), 0x11223344)

        var reparsed = decode_wire(msg.to_wire_bytes())
        assert_equal(len(reparsed.body), len(body))


def test_header_decode_validates_unknown_fields_nesting_and_mismatches() raises:
    var codes = List[UInt8]()
    var vals = List[Value]()
    codes.append(1)
    vals.append(Value.of_object_path("/ok"))
    codes.append(10)
    vals.append(Value.of_u64(99))
    codes.append(42)
    vals.append(Value.of_str("extra"))
    codes.append(255)
    vals.append(Value.of_bytes(bytes_list2([1, 2, 3])))
    var valid_unknown = build_frame(False, 4, FLAG_NONE, 1, List[UInt8](), codes, vals)
    assert_equal(decode_wire(valid_unknown).header.path.value(), "/ok")

    # Variant nesting: `62` extra levels stay within the limit, `63` exceed it.
    var fields62 = List[UInt8]()
    fields62.append(200)
    for _ in range(62):
        fields62.extend(bytes_list2([1, ord("v"), 0]))
    fields62.extend(bytes_list2([1, ord("y"), 0, 0x5A]))
    assert_false(fails(raw_single_field_frame(fields62)))
    var fields63 = List[UInt8]()
    fields63.append(200)
    for _ in range(63):
        fields63.extend(bytes_list2([1, ord("v"), 0]))
    fields63.extend(bytes_list2([1, ord("y"), 0, 0x5A]))
    assert_true(fails(raw_single_field_frame(fields63)))

    var raw_bad = List[List[UInt8]]()
    raw_bad.append(raw_single_field_frame(bytes_list2([0, 1, ord("y"), 0, 1])))
    raw_bad.append(raw_single_field_frame(bytes_list2([1, 1, ord("t"), 0, 0, 0])))
    raw_bad.append(raw_single_field_frame(bytes_list2([200, 1, ord("u"), 0, 0, 0])))
    raw_bad.append(raw_single_field_frame(bytes_list2([200, 1, ord("s"), 1, 0, 0, 0, 0])))
    raw_bad.append(raw_single_field_frame(bytes_list2([2, 1, ord("s"), 0, 3, 0, 0, 0, ord("a"), 0, ord("b"), 0])))
    for r in raw_bad:
        assert_true(fails(r))

    var zero_rs_codes = List[UInt8]()
    zero_rs_codes.append(5)
    var zero_rs_vals = List[Value]()
    zero_rs_vals.append(Value.of_u32(0))
    assert_true(fails(build_frame(False, 2, FLAG_NONE, 1, List[UInt8](), zero_rs_codes, zero_rs_vals)))

    var dup_codes = List[UInt8]()
    dup_codes.append(2)
    dup_codes.append(2)
    var dup_vals = List[Value]()
    dup_vals.append(Value.of_str("a.b"))
    dup_vals.append(Value.of_str("c.d"))
    assert_true(fails(build_frame(False, 4, FLAG_NONE, 1, List[UInt8](), dup_codes, dup_vals)))

    var pad_codes = List[UInt8]()
    pad_codes.append(1)
    var pad_vals = List[Value]()
    pad_vals.append(Value.of_object_path("/p"))
    var bad_pad = build_frame(False, 4, FLAG_NONE, 1, List[UInt8](), pad_codes, pad_vals)
    bad_pad[27] = 0x7F
    assert_true(fails(bad_pad))

    # Mismatched wire types per header field are rejected.
    var mismatch_codes = List[UInt8]()
    var mismatch_vals = List[Value]()
    mismatch_codes.append(1)
    mismatch_vals.append(Value.of_str("/p"))
    mismatch_codes.append(2)
    mismatch_vals.append(Value.of_u32(1))
    mismatch_codes.append(5)
    mismatch_vals.append(Value.of_str("7"))
    mismatch_codes.append(9)
    mismatch_vals.append(Value.of_i32(1))
    for k in range(len(mismatch_codes)):
        var one_c = List[UInt8]()
        one_c.append(mismatch_codes[k])
        var one_v = List[Value]()
        one_v.append(mismatch_vals[k].copy())
        var raw = build_frame(False, 4, FLAG_NONE, 1, List[UInt8](), one_c, one_v)
        assert_true(fails_hdr(raw))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
