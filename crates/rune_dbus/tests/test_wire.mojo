# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/wire_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-platform D-Bus v1 wire codec, alignment, nesting depth, message framing, and match rule tests.

Deviations: Rust typed tuples/HashMaps in the test bodies become `Value` trees; `#[test]` closures
that take generic encoders are plain nested `def`s with explicit depth; `Error::Protocol(_)`
matches are `raises` checks (the message text is checked where the Rust test checks it).
The Unix FD mismatch case passes a raw fd number (3) instead of a `UnixStream` fd, since only the
count is checked."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_dbus.names import ObjectPath, Signature, bytes_of
from rune_dbus.value import Value, ValueKind
from rune_dbus.encode import Encoder, EncodedBody, encode_body
from rune_dbus.decode import Decoder
from rune_dbus.message import Message, MessageType, FLAG_NONE, FLAG_NO_REPLY_EXPECTED, parse_header_checked
from rune_dbus.match_rule import MatchRule
from rune_dbus.error import is_unavailable_error_name


def new_decoder(bytes: List[UInt8], big_endian: Bool) -> Decoder:
    return Decoder(bytes.copy(), big_endian, List[Int32]())


def bytes_list(vals: List[Int]) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(UInt8(v))
    return out^


def dict_get(v: Value, key: String) -> Optional[Value]:
    var d = v.unwrap_variants()
    for i in range(len(d.items)):
        var k = d.items[i].as_str()
        if k and k.value() == key:
            return d.vals[i].copy()
    return None


def test_empty_array_pads_to_element_alignment_for_8byte_elements() raises:
    # Empty `a{sv}` at offset 0 (length 0, then 4 pad bytes to align 8), then a u8 marker at 8.
    var enc = Encoder()
    enc.write_value_raw(Value.of_dict("s", "v", List[Value](), List[Value]()))
    enc.write_u8(0xAA)
    var bytes = enc.as_bytes()
    assert_equal(len(bytes), 9)
    assert_equal(Int(bytes[0]), 0)
    assert_equal(Int(bytes[7]), 0)
    assert_equal(Int(bytes[8]), 0xAA)
    var dec = new_decoder(bytes, False)
    var decoded = dec.decode_value_with_sig("a{sv}")
    assert_equal(len(decoded.items), 0)
    assert_equal(Int(dec.read_u8()), 0xAA)


def test_struct_always_aligns_to_8_bytes_with_no_trailing_padding() raises:
    var enc = Encoder()
    enc.write_u8(1)
    var fields = List[Value]()
    fields.append(Value.of_u8(2))
    fields.append(Value.of_u16(3))
    enc.write_value_raw(Value.of_struct(fields^))
    enc.write_u8(4)
    var bytes = enc.as_bytes()
    assert_equal(len(bytes), 13)
    assert_equal(Int(bytes[0]), 1)
    for k in range(1, 8):
        assert_equal(Int(bytes[k]), 0)
    assert_equal(Int(bytes[8]), 2)
    assert_equal(Int(bytes[9]), 0)
    assert_equal(Int(bytes[10]), 3)
    assert_equal(Int(bytes[11]), 0)
    assert_equal(Int(bytes[12]), 4)

    var dec = new_decoder(bytes, False)
    assert_equal(Int(dec.read_u8()), 1)
    var s = dec.decode_value_with_sig("(yq)")
    assert_true(s == Value.of_struct([Value.of_u8(2), Value.of_u16(3)]))
    assert_equal(Int(dec.read_u8()), 4)


def test_big_endian_decoder_matches_little_endian_values() raises:
    var be = List[UInt8]()
    be.extend(bytes_list([0x12, 0x34, 0, 0]))
    be.extend(bytes_list([0xDE, 0xAD, 0xBE, 0xEF]))
    be.extend(bytes_list([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xD6]))
    be.extend(bytes_list([0, 0, 0, 2]))
    be.extend(bytes_list([ord("h"), ord("i"), 0]))
    var dec = new_decoder(be, True)
    assert_equal(Int(dec.read_u16()), 0x1234)
    assert_equal(Int(dec.read_u32()), 0xDEADBEEF)
    assert_equal(Int(dec.read_i64()), -42)
    assert_equal(dec.read_str(), "hi")


def test_nested_variants_and_dynamic_containers_round_trip() raises:
    var fs = List[Value]()
    fs.append(Value.of_f64(0.25))
    fs.append(Value.of_f64(0.5))
    fs.append(Value.of_f64(0.75))
    var double_wrapped = Value.of_variant(Value.of_struct(fs^))
    var items = List[Value]()
    items.append(Value.of_str("alpha"))
    items.append(Value.of_u32(99))
    items.append(double_wrapped.copy())
    var variant_array = Value.of_array("v", items^)
    var keys = List[Value]()
    var vals = List[Value]()
    keys.append(Value.of_str("nested"))
    vals.append(double_wrapped.copy())
    keys.append(Value.of_str("items"))
    vals.append(variant_array.copy())
    keys.append(Value.of_str("raw"))
    vals.append(Value.of_variant(Value.of_bytes([1, 2, 3, 4])))
    var dict = Value.of_dict("s", "v", keys^, vals^)

    var body_vals = List[Value]()
    body_vals.append(Value.of_str("org.freedesktop.appearance"))
    body_vals.append(dict.copy())
    var body = encode_body(body_vals)
    assert_equal(body.signature, "sa{sv}")

    var dec = new_decoder(body.bytes, False)
    var ns = dec.read_str()
    var decoded = dec.decode_value_with_sig("a{sv}")
    assert_equal(ns, "org.freedesktop.appearance")
    assert_true(dict_get(decoded, "nested").value() == double_wrapped)
    assert_true(dict_get(decoded, "items").value() == variant_array)
    assert_true(dict_get(decoded, "raw").value() == Value.of_variant(Value.of_bytes([1, 2, 3, 4])))

    var unwrapped = dict_get(decoded, "nested").value().unwrap_variants()
    assert_true(unwrapped.as_struct().value() == [Value.of_f64(0.25), Value.of_f64(0.5), Value.of_f64(0.75)])


def test_depth_limit_rejects_deeply_nested_variants_without_overflow() raises:
    var wire = List[UInt8]()
    for _ in range(66):
        wire.extend(bytes_list([1, ord("v"), 0]))
    wire.extend(bytes_list([1, ord("y"), 0, 42]))
    var dec = new_decoder(wire, False)
    var raised = False
    try:
        _ = dec.read_value()
    except e:
        raised = True
        assert_true(String(e).find("nesting").value() >= 0)
    assert_true(raised)


def test_signature_and_object_path_validation() raises:
    _ = ObjectPath.new("/")
    _ = ObjectPath.new("/org/a11y/atspi/accessible/root")
    assert_false(_raises_obj(""))
    assert_false(_raises_obj("org/a11y"))
    assert_false(_raises_obj("/org/a11y/"))
    assert_false(_raises_obj("/org//a11y"))
    assert_false(_raises_obj("/org/bad-dash"))

    _ = Signature.new("")
    _ = Signature.new("sa{sv}as")
    _ = Signature.new_single("((so)(so)(so)iiassusau)")
    assert_false(_raises_single("sa{sv}"))
    assert_false(_raises_sig("()"))
    assert_false(_raises_sig("{sv}"))
    assert_false(_raises_sig("a{vs}"))
    assert_false(_raises_sig("a{sv"))
    assert_false(_raises_sig("(" * 70))


def _raises_obj(p: String) -> Bool:
    try:
        _ = ObjectPath.new(p)
        return True
    except:
        return False


def _raises_sig(s: String) -> Bool:
    try:
        _ = Signature.new(s)
        return True
    except:
        return False


def _raises_single(s: String) -> Bool:
    try:
        _ = Signature.new_single(s)
        return True
    except:
        return False


def test_message_wire_framing_round_trips_and_pads_header_to_8_bytes() raises:
    var vals = List[Value]()
    var inner = List[Value]()
    inner.append(Value.of_str(":1.42"))
    inner.append(Value.of_object_path("/org/a11y/atspi/accessible/root"))
    vals.append(Value.of_struct(inner^))
    var msg = Message.method_call(
        7,
        "org.a11y.atspi.Registry",
        "/org/a11y/atspi/accessible/root",
        "org.a11y.atspi.Socket",
        "Embed",
        FLAG_NONE,
        vals^,
    )
    var wire = msg.to_wire_bytes()
    var prefix = List[UInt8]()
    for k in range(16):
        prefix.append(wire[k])
    var lens = Message.parse_frame_lengths(prefix)
    assert_equal(lens[0] % 8, 0)
    assert_equal(lens[1], len(wire))

    var parsed = Message.from_wire(wire, List[Int32]())
    assert_true(parsed.header.msg_type == MessageType.MethodCall)
    assert_equal(Int(parsed.header.serial), 7)
    assert_equal(parsed.header.destination.value(), "org.a11y.atspi.Registry")
    assert_equal(parsed.header.path.value(), "/org/a11y/atspi/accessible/root")
    assert_equal(parsed.header.interface.value(), "org.a11y.atspi.Socket")
    assert_equal(parsed.header.member.value(), "Embed")
    assert_equal(parsed.header.signature, "(so)")
    var body = parsed.decode_body_as("(so)")
    var st = body[0].as_struct().value().copy()
    assert_equal(st[0].as_str().value(), ":1.42")
    assert_equal(st[1].as_object_path().value(), "/org/a11y/atspi/accessible/root")


def test_error_reply_maps_to_unified_method_error() raises:
    var err_msg = Message.error_reply(
        9, 7, ":1.42", "org.freedesktop.DBus.Error.ServiceUnknown", "The name org.a11y.Bus was not provided"
    )
    var err = err_msg.into_method_error()
    assert_equal(err.error_name(), "org.freedesktop.DBus.Error.ServiceUnknown")
    assert_true(err.is_service_unavailable())
    assert_true(is_unavailable_error_name("org.freedesktop.portal.Error.NotFound"))
    assert_false(is_unavailable_error_name("org.freedesktop.DBus.Error.Failed"))


def test_match_rule_formatting_and_client_side_matching() raises:
    var rule = (
        MatchRule.signal()
        .with_sender("org.a11y.Bus")
        .with_path("/org/a11y/bus")
        .with_interface("org.freedesktop.DBus.Properties")
        .with_member("PropertiesChanged")
        .with_arg(0, "org.a11y.Status")
    )
    assert_equal(
        rule.to_rule_string(),
        "type='signal',sender='org.a11y.Bus',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged',path='/org/a11y/bus',arg0='org.a11y.Status'",
    )
    var pc = List[Value]()
    pc.append(Value.of_str("org.a11y.Status"))
    pc.append(Value.of_dict("s", "v", List[Value](), List[Value]()))
    pc.append(Value.of_array("s", List[Value]()))
    var sig = Message.signal(1, None, "/org/a11y/bus", "org.freedesktop.DBus.Properties", "PropertiesChanged", pc^)
    # The bus daemon stamps well-known-sender signals with the owner's unique name.
    sig.header.sender = ":1.15"
    assert_true(rule.matches(sig))

    var unique_rule = MatchRule.signal().with_sender(":1.99")
    assert_false(unique_rule.matches(sig))

    var ns_rule = (
        MatchRule.signal()
        .with_interface("org.freedesktop.DBus")
        .with_member("NameOwnerChanged")
        .with_arg0namespace("dev.rune.App")
        .with_arg(2, "")
    )
    var nv = List[Value]()
    nv.append(Value.of_str("dev.rune.App.child"))
    nv.append(Value.of_str(":1.5"))
    nv.append(Value.of_str(""))
    var noc = Message.signal(2, None, "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged", nv^)
    assert_true(ns_rule.matches(noc))
    var ov = List[Value]()
    ov.append(Value.of_str("dev.rune.AppOther"))
    ov.append(Value.of_str(":1.5"))
    ov.append(Value.of_str(""))
    var other_noc = Message.signal(3, None, "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameOwnerChanged", ov^)
    assert_false(ns_rule.matches(other_noc))


def test_big_endian_message_reserialization_preserves_endianness_and_body() raises:
    # Big-endian SIGNAL frame with body (u32(0x12345678), str("be")).
    var enc = Encoder()
    enc.big_endian = True
    enc.write_u32(0x1234_5678)
    enc.write_str("be")
    var body = enc.as_bytes()

    var hdr = Encoder()
    hdr.big_endian = True
    hdr.write_u8(UInt8(ord("B")))
    hdr.write_u8(4)
    hdr.write_u8(FLAG_NO_REPLY_EXPECTED)
    hdr.write_u8(1)
    hdr.write_u32(UInt32(len(body)))
    hdr.write_u32(11)
    var pos = hdr.begin_array(8)
    hdr.begin_struct()
    hdr.write_u8(1)
    hdr.write_variant_str("o", Value.of_object_path("/be"))
    hdr.end_struct()
    hdr.begin_struct()
    hdr.write_u8(8)
    hdr.write_variant_str("g", Value.of_signature("us"))
    hdr.end_struct()
    hdr.end_array(pos[0], pos[1])
    hdr.align(8)
    var raw = hdr.as_bytes()
    raw.extend(body.copy())

    var parsed = Message.from_wire(raw, List[Int32]())
    var got = parsed.decode_body_as("us")
    assert_equal(Int(got[0].as_u32().value()), 0x1234_5678)
    assert_equal(got[1].as_str().value(), "be")

    var reserialized = parsed.to_wire_bytes()
    assert_equal(Int(reserialized[0]), ord("B"))
    var reparsed = Message.from_wire(reserialized, List[Int32]())
    var got2 = reparsed.decode_body_as("us")
    assert_equal(Int(got2[0].as_u32().value()), 0x1234_5678)
    assert_equal(got2[1].as_str().value(), "be")


def test_decode_body_rejects_mismatched_signature_and_trailing_bytes() raises:
    var args = List[Value]()
    args.append(Value.of_u32(42))
    args.append(Value.of_str("extra"))
    var msg = Message.signal(1, None, "/p", "dev.rune.T", "Sig", args^)
    var raised = False
    try:
        _ = msg.decode_body_as("u")
    except:
        raised = True
    assert_true(raised)

    var one = List[Value]()
    one.append(Value.of_u32(7))
    var wire = Message.signal(2, None, "/p", "dev.rune.T", "Sig", one^).to_wire_bytes()
    # Body length 4 -> 8 and 4 garbage bytes appended.
    wire[4] = 8
    wire[5] = 0
    wire[6] = 0
    wire[7] = 0
    wire.extend(bytes_list([0xDE, 0xAD, 0xBE, 0xEF]))
    var bad = Message.from_wire(wire, List[Int32]())
    raised = False
    try:
        _ = bad.decode_body_as("u")
    except:
        raised = True
    assert_true(raised)


def test_encode_body_tuples_have_no_outer_struct_parens() raises:
    assert_equal(encode_body(List[Value]()).signature, "")
    var one = List[Value]()
    one.append(Value.of_u32(0))
    assert_equal(encode_body(one).signature, "u")
    var st = List[Value]()
    st.append(Value.of_str(""))
    st.append(Value.of_object_path("/"))
    var wrapped = List[Value]()
    wrapped.append(Value.of_struct(st^))
    assert_equal(encode_body(wrapped).signature, "(so)")
    var four = List[Value]()
    four.append(Value.of_str(""))
    four.append(Value.of_u32(0))
    four.append(Value.of_str(""))
    four.append(Value.of_str(""))
    assert_equal(encode_body(four).signature, "suss")


def test_frame_header_rejects_oversized_fields_nonzero_padding_overrun_trailing_and_fd_mismatch() raises:
    for bad_fields_len in [64 * 1024 * 1024 + 1, 0xFFFF_FFFF]:
        var prefix = List[UInt8]()
        prefix.extend(bytes_list([ord("l"), 4, 0, 1]))
        prefix.extend(bytes_list([0, 0, 0, 0]))
        prefix.extend(bytes_list([1, 0, 0, 0]))
        var fl = UInt32(bad_fields_len)
        prefix.append(UInt8(fl & 0xFF))
        prefix.append(UInt8((fl >> 8) & 0xFF))
        prefix.append(UInt8((fl >> 16) & 0xFF))
        prefix.append(UInt8((fl >> 24) & 0xFF))
        assert_false(_frame_lengths_ok(prefix))

    var valid = _build_frame(11, 0)
    assert_true(_parse_ok(valid))
    assert_false(_parse_ok(_build_frame(11, 0x01)))
    assert_false(_parse_ok(_build_frame(10, 0)))
    var trailing = valid.copy()
    trailing.append(0)
    assert_false(_parse_ok(trailing))

    var fd_hdr = Encoder()
    fd_hdr.write_u8(UInt8(ord("l")))
    fd_hdr.write_u8(4)
    fd_hdr.write_u8(0)
    fd_hdr.write_u8(1)
    fd_hdr.write_u32(0)
    fd_hdr.write_u32(2)
    var pos = fd_hdr.begin_array(8)
    fd_hdr.begin_struct()
    fd_hdr.write_u8(9)
    fd_hdr.write_variant_str("u", Value.of_u32(1))
    fd_hdr.end_struct()
    fd_hdr.end_array(pos[0], pos[1])
    fd_hdr.align(8)
    assert_false(_parse_ok(fd_hdr.as_bytes()))

    var fds = List[Int32]()
    fds.append(3)
    var raised = False
    try:
        _ = Message.from_wire(valid, fds^)
    except:
        raised = True
    assert_true(raised)


def _frame_lengths_ok(prefix: List[UInt8]) -> Bool:
    try:
        _ = Message.parse_frame_lengths(prefix)
        return True
    except:
        return False


def _parse_ok(raw: List[UInt8]) -> Bool:
    try:
        _ = Message.from_wire(raw, List[Int32]())
        return True
    except:
        return False


def _build_frame(fields_len: UInt32, pad_byte: UInt8) raises -> List[UInt8]:
    """Minimal 32-byte little-endian frame with one PATH="/p" field, 5 pad bytes after it."""
    var hdr = Encoder()
    hdr.write_u8(UInt8(ord("l")))
    hdr.write_u8(4)
    hdr.write_u8(0)
    hdr.write_u8(1)
    hdr.write_u32(0)
    hdr.write_u32(1)
    hdr.write_u32(fields_len)
    hdr.begin_struct()
    hdr.write_u8(1)
    hdr.write_variant_str("o", Value.of_object_path("/p"))
    hdr.end_struct()
    var fields_end = hdr.len()
    assert_equal(fields_end, 27)
    hdr.align(8)
    var raw = hdr.as_bytes()
    raw[fields_end] = pad_byte
    return raw^


def test_encoder_enforces_depth_limit_and_variant_single_complete_type() raises:
    var enc = Encoder()
    var raised = False
    try:
        enc.write_variant_str("", Value.of_u8(0))
    except:
        raised = True
    assert_true(raised)
    raised = False
    try:
        enc.write_variant_str("us", Value.of_u8(0))
    except:
        raised = True
    assert_true(raised)

    assert_true(_nest_structs(64))
    assert_false(_nest_structs(65))
    assert_true(_nest_arrays(64))
    assert_false(_nest_arrays(65))

    var deep = Value.of_u8(1)
    for _ in range(64):
        deep = Value.of_variant(deep^)
    var e2 = Encoder()
    raised = False
    try:
        e2.encode_variant(deep)
    except:
        raised = True
    assert_true(raised)


def _nest_structs(depth: Int) raises -> Bool:
    """True if `depth` nested struct levels can be encoded."""
    var enc = Encoder()
    try:
        _nest_struct_rec(enc, depth)
        return True
    except:
        return False


def _nest_struct_rec(mut enc: Encoder, depth: Int) raises:
    if depth == 0:
        enc.write_u8(1)
        return
    enc.begin_struct()
    try:
        _nest_struct_rec(enc, depth - 1)
    except e:
        enc.leave_depth()
        raise e^
    enc.end_struct()


def _nest_arrays(depth: Int) raises -> Bool:
    var enc = Encoder()
    try:
        _nest_array_rec(enc, depth)
        return True
    except:
        return False


def _nest_array_rec(mut enc: Encoder, depth: Int) raises:
    if depth == 0:
        enc.write_u8(1)
        return
    var pos = enc.begin_array(1)
    try:
        _nest_array_rec(enc, depth - 1)
    except e:
        enc.leave_depth()
        raise e^
    enc.end_array(pos[0], pos[1])


def _invalid_values() -> List[Value]:
    var out = List[Value]()
    out.append(Value.of_array("", List[Value]()))
    out.append(Value.of_array("us", List[Value]()))
    var s1 = List[Value]()
    s1.append(Value.of_str("bad"))
    out.append(Value.of_array("u", s1^))
    var v1 = List[Value]()
    v1.append(Value.of_variant(Value.of_u32(1)))
    out.append(Value.of_array("u", v1^))
    out.append(Value.of_dict("", "s", List[Value](), List[Value]()))
    out.append(Value.of_dict("ss", "s", List[Value](), List[Value]()))
    out.append(Value.of_dict("v", "s", List[Value](), List[Value]()))
    out.append(Value.of_dict("as", "s", List[Value](), List[Value]()))
    out.append(Value.of_dict("(s)", "s", List[Value](), List[Value]()))
    out.append(Value.of_dict("s", "", List[Value](), List[Value]()))
    out.append(Value.of_dict("s", "us", List[Value](), List[Value]()))
    var k1 = List[Value]()
    k1.append(Value.of_u32(1))
    var v2 = List[Value]()
    v2.append(Value.of_u32(2))
    out.append(Value.of_dict("s", "u", k1^, v2^))
    var k2 = List[Value]()
    k2.append(Value.of_str("k"))
    var v3 = List[Value]()
    v3.append(Value.of_str("v"))
    out.append(Value.of_dict("s", "u", k2^, v3^))
    return out^


def test_value_signature_and_encode_reject_invalid_containers_and_mismatched_elements() raises:
    for bad in _invalid_values():
        assert_false(_sig_ok(bad))
        assert_false(_encode_ok(bad))
        assert_false(_raw_ok(bad))

    var deep = Value.of_u8(1)
    for _ in range(65):
        var inner = List[Value]()
        inner.append(deep^)
        deep = Value.of_struct(inner^)
    assert_false(_sig_ok(deep))

    var entries_k = List[Value]()
    entries_k.append(Value.of_str("a"))
    entries_k.append(Value.of_str("b"))
    var entries_v = List[Value]()
    entries_v.append(Value.of_u32(1))
    entries_v.append(Value.of_variant(Value.of_bool(True)))
    var valid_var_dict = Value.of_dict("s", "v", entries_k^, entries_v^)
    assert_equal(valid_var_dict.value_signature().as_str(), "a{sv}")
    assert_true(_encode_ok(valid_var_dict))


def _sig_ok(v: Value) -> Bool:
    try:
        _ = v.value_signature()
        return True
    except:
        return False


def _encode_ok(v: Value) -> Bool:
    var enc = Encoder()
    try:
        enc.encode_variant(v)
        return True
    except:
        return False


def _raw_ok(v: Value) -> Bool:
    var enc = Encoder()
    try:
        enc.write_value_raw(v)
        return True
    except:
        return False


def _wrap_structs(var v: Value, count: Int) -> Value:
    var cur = v^
    for _ in range(count):
        var inner = List[Value]()
        inner.append(cur^)
        cur = Value.of_struct(inner^)
    return cur^


def _nest_typed_dicts(var v: Value, count: Int) raises -> Value:
    var cur = v^
    for _ in range(count):
        var vs = cur.value_signature()
        var keys = List[Value]()
        keys.append(Value.of_str("k"))
        var vals = List[Value]()
        vals.append(cur^)
        cur = Value.of_dict("s", vs.as_str(), keys^, vals^)
    return cur^


def _nest_var_dicts(var v: Value, count: Int) -> Value:
    var cur = v^
    for _ in range(count):
        var keys = List[Value]()
        keys.append(Value.of_str("k"))
        var vals = List[Value]()
        vals.append(cur^)
        cur = Value.of_dict("s", "v", keys^, vals^)
    return cur^


def _decode_ok_sig(bytes: List[UInt8], sig: String) -> Bool:
    var dec = new_decoder(bytes, False)
    try:
        _ = dec.decode_value_with_sig(sig)
        return True
    except:
        return False


def _nest_byte_vec(mut enc: Encoder, count: Int) raises:
    if count == 0:
        enc.write_value_raw(Value.of_bytes([7]))
        return
    enc.begin_struct()
    try:
        _nest_byte_vec(enc, count - 1)
    except e:
        enc.leave_depth()
        raise e^
    enc.end_struct()


def _decode_byte_vec(mut dec: Decoder, count: Int) raises -> List[UInt8]:
    if count == 0:
        return dec.read_byte_slice()
    dec.begin_struct()
    try:
        var out = _decode_byte_vec(dec, count - 1)
        dec.end_struct()
        return out^
    except e:
        dec.leave_depth()
        raise e^


def _variant_bytes_wire(variants: Int) -> List[UInt8]:
    var wire = List[UInt8]()
    for _ in range(variants - 1):
        wire.extend(bytes_list([1, ord("v"), 0]))
    wire.extend(bytes_list([2, ord("a"), ord("y"), 0]))
    while len(wire) % 4 != 0:
        wire.append(0)
    wire.extend(bytes_list([1, 0, 0, 0]))
    wire.append(7)
    return wire^


def test_bytes_and_nested_dict_match_max_depth_across_encoder_and_signature() raises:
    var bytes_64 = _wrap_structs(Value.of_bytes([7]), 63)
    var bytes_65 = _wrap_structs(Value.of_bytes([7]), 64)
    var bytes_64_sig = bytes_64.value_signature()
    var bytes_65_sig = "(" * 64 + "ay" + ")" * 64
    var raw64 = Encoder()
    raw64.write_value_raw(bytes_64)
    var d64 = new_decoder(raw64.as_bytes(), False)
    assert_true(d64.decode_value_with_sig(bytes_64_sig.as_str()) == bytes_64)
    assert_false(_sig_ok(bytes_65))
    assert_false(_raw_ok(bytes_65))
    var dec65 = new_decoder(raw64.as_bytes(), False)
    var msg65 = String()
    try:
        _ = dec65.decode_value_with_sig(bytes_65_sig)
    except e:
        msg65 = String(e)
    assert_true(msg65.find("signature exceeds maximum nesting depth").value() >= 0)

    var vec64 = Encoder()
    _nest_byte_vec(vec64, 63)
    var vd = new_decoder(vec64.as_bytes(), False)
    assert_equal(_decode_byte_vec(vd, 63)[0], 7)
    var raised = False
    try:
        var e2 = Encoder()
        _nest_byte_vec(e2, 64)
    except:
        raised = True
    assert_true(raised)
    raised = False
    var msg_vec = String()
    try:
        var vd2 = new_decoder(vec64.as_bytes(), False)
        _ = _decode_byte_vec(vd2, 64)
    except e:
        raised = True
        msg_vec = String(e)
    assert_true(raised)
    assert_true(msg_vec.find("wire nesting").value() >= 0)

    var dv63 = new_decoder(_variant_bytes_wire(63), False)
    assert_true(dv63.read_value().unwrap_variants() == Value.of_bytes([7]))
    raised = False
    try:
        var dv64 = new_decoder(_variant_bytes_wire(64), False)
        _ = dv64.read_value()
    except:
        raised = True
    assert_true(raised)

    var ba = List[Value]()
    ba.append(Value.of_bytes([7]))
    var bytes_arr = Value.of_array("ay", ba^)
    var bytes_arr_64 = _wrap_structs(bytes_arr.copy(), 62)
    var bytes_arr_65 = _wrap_structs(bytes_arr.copy(), 63)
    var bytes_arr_64_sig = bytes_arr_64.value_signature()
    var bytes_arr_65_sig = "(" * 63 + "aay" + ")" * 63
    var raw_arr = Encoder()
    raw_arr.write_value_raw(bytes_arr_64)
    var da64 = new_decoder(raw_arr.as_bytes(), False)
    assert_true(da64.decode_value_with_sig(bytes_arr_64_sig.as_str()) == bytes_arr_64)
    assert_false(_sig_ok(bytes_arr_65))
    assert_false(_raw_ok(bytes_arr_65))
    assert_false(_decode_ok_sig(raw_arr.as_bytes(), bytes_arr_65_sig))

    # Typed dicts count +2 per level: 32 * 2 = 64.
    var dict_64 = _nest_typed_dicts(Value.of_u8(1), 32)
    var d65 = List[Value]()
    d65.append(dict_64.copy())
    var dict_65 = Value.of_struct(d65^)
    var dict_sig = dict_64.value_signature()
    var raw_d = Encoder()
    raw_d.write_value_raw(dict_64)
    assert_true(_decode_ok_sig(raw_d.as_bytes(), dict_sig.as_str()))
    assert_false(_sig_ok(dict_65))
    assert_false(_raw_ok(dict_65))
    assert_false(_encode_ok(dict_64))

    # a{sv} counts +3 per entry: 21 * 3 = 63.
    var empty_dict = Value.of_dict("s", "y", List[Value](), List[Value]())
    var ok_k = List[Value]()
    ok_k.append(Value.of_str("k"))
    var ok_v = List[Value]()
    ok_v.append(Value.of_u8(1))
    var one_dict = Value.of_dict("s", "y", ok_k^, ok_v^)
    var empty_var_arr = Value.of_array("v", List[Value]())
    var one_var_arr_items = List[Value]()
    one_var_arr_items.append(Value.of_u8(1))
    var one_var_arr = Value.of_array("v", one_var_arr_items^)
    var empty_byte_arr = Value.of_array("y", List[Value]())

    for leaf_idx in range(3):
        var leaf: Value
        if leaf_idx == 0:
            leaf = Value.of_u8(1)
        elif leaf_idx == 1:
            leaf = empty_dict.copy()
        else:
            leaf = empty_var_arr.copy()
        var ok = _nest_var_dicts(leaf^, 21)
        assert_true(_sig_ok(ok))
        assert_true(_raw_ok(ok))
    assert_true(_encode_ok(_nest_var_dicts(Value.of_u8(1), 21)))

    var bad_leaves = List[Value]()
    bad_leaves.append(one_dict.copy())
    bad_leaves.append(one_var_arr.copy())
    var sd = List[Value]()
    sd.append(empty_dict.copy())
    bad_leaves.append(Value.of_struct(sd^))
    var sb = List[Value]()
    sb.append(empty_byte_arr.copy())
    bad_leaves.append(Value.of_struct(sb^))
    var sbytes = List[Value]()
    sbytes.append(Value.of_bytes(List[UInt8]()))
    bad_leaves.append(Value.of_struct(sbytes^))
    for leaf in bad_leaves:
        var err = _nest_var_dicts(leaf.copy(), 21)
        assert_false(_sig_ok(err))
        assert_false(_raw_ok(err))


def test_decode_value_with_sig_rejects_malformed_and_utf8_signatures_without_panic() raises:
    var payload = List[UInt8]()
    for _ in range(32):
        payload.append(0)
    var sigs = List[String]()
    sigs.append("")
    sigs.append("(\u00e9")
    sigs.append("a{")
    sigs.append("a{}")
    sigs.append("a{\u00e9}")
    sigs.append("()")
    sigs.append("(u")
    sigs.append("uu")
    sigs.append("a{vs}")
    sigs.append("a")
    sigs.append("{su}")
    sigs.append("a{su")
    sigs.append("\u00e9")
    for sig in sigs:
        var dec = new_decoder(payload, False)
        var raised = False
        try:
            _ = dec.decode_value_with_sig(sig)
        except:
            raised = True
        assert_true(raised)
        assert_equal(dec.pos, 0)
    var valid_payload: List[UInt8] = [7, 0, 0, 0, 9, 0, 0, 0]
    var dec = new_decoder(valid_payload, False)
    assert_true(dec.decode_value_with_sig("(uy)") == Value.of_struct([Value.of_u32(7), Value.of_u8(9)]))


def test_align_and_array_helpers_reject_non_dbus_alignments() raises:
    var bads = List[Int]()
    bads.extend([0, 3, 5, 6, 7, 16, -1])
    for bad in bads:
        var raw = List[UInt8]()
        for _ in range(16):
            raw.append(0)
        var dec = new_decoder(raw, False)
        assert_equal(Int(dec.read_u8()), 0)
        var raised = False
        try:
            dec.align(bad)
        except:
            raised = True
        assert_true(raised)
        assert_equal(dec.pos, 1)

        var arr_dec = new_decoder(raw, False)
        raised = False
        try:
            _ = arr_dec.read_array_end(bad)
        except:
            raised = True
        assert_true(raised)
        assert_equal(arr_dec.pos, 0)

        var enc = Encoder()
        enc.write_u8(0xAB)
        enc.align(bad)
        assert_equal(len(enc.as_bytes()), 1)
        raised = False
        try:
            _ = enc.begin_array(bad)
        except:
            raised = True
        assert_true(raised)
        assert_equal(len(enc.as_bytes()), 1)
    for good in [1, 2, 4, 8]:
        var raw = List[UInt8]()
        for _ in range(16):
            raw.append(0)
        var dec = new_decoder(raw, False)
        _ = dec.read_u8()
        dec.align(good)
        assert_equal(dec.pos, good)
        var enc = Encoder()
        enc.write_u8(1)
        enc.align(good)
        assert_equal(enc.len(), good)
        var p = enc.begin_array(good)
        enc.end_array(p[0], p[1])


def test_encoded_body_rejects_non_basic_map_keys_and_overlong_body_signatures() raises:
    var enc = Encoder()
    var bad_hash = Value.of_dict("ay", "u", List[Value](), List[Value]())
    var raised = False
    try:
        enc.write_value_raw(bad_hash)
    except:
        raised = True
    assert_true(raised)
    assert_true(enc.is_empty())
    var a1 = List[Value]()
    a1.append(bad_hash.copy())
    raised = False
    try:
        _ = encode_body(a1)
    except:
        raised = True
    assert_true(raised)

    # Four structs of eight structs of eight u8 each: the body signature is 328 bytes (> 255).
    var overlong = List[Value]()
    for _ in range(4):
        var t64 = List[Value]()
        for _ in range(8):
            var t8 = List[Value]()
            for _ in range(8):
                t8.append(Value.of_u8(0))
            t64.append(Value.of_struct(t8^))
        overlong.append(Value.of_struct(t64^))
    raised = False
    try:
        _ = encode_body(overlong)
    except:
        raised = True
    assert_true(raised)


def _codes1(code: UInt8) -> List[UInt8]:
    var c = List[UInt8]()
    c.append(code)
    return c^


def _vals1(var v: Value) -> List[Value]:
    var vs = List[Value]()
    vs.append(v^)
    return vs^


def _header_frame(big_endian: Bool, msg_type: UInt8, flags: UInt8, serial: UInt32, body: List[UInt8], codes: List[UInt8], vals: List[Value]) raises -> List[UInt8]:
    """Header with the given (code, variant value) fields, then the body."""
    var hdr = Encoder()
    hdr.big_endian = big_endian
    hdr.write_u8(UInt8(ord("B")) if big_endian else UInt8(ord("l")))
    hdr.write_u8(msg_type)
    hdr.write_u8(flags)
    hdr.write_u8(1)
    hdr.write_u32(UInt32(len(body)))
    hdr.write_u32(serial)
    var pos = hdr.begin_array(8)
    for k in range(len(codes)):
        hdr.begin_struct()
        hdr.write_u8(codes[k])
        hdr.encode_variant(vals[k])
        hdr.end_struct()
    hdr.end_array(pos[0], pos[1])
    hdr.align(8)
    var raw = hdr.as_bytes()
    raw.extend(body.copy())
    return raw^



def test_frame_header_rejects_code_zero_duplicate_fields_zero_reply_serial_and_nested_variants() raises:
    var empty = List[UInt8]()
    var bad_frames = List[List[UInt8]]()
    var c0: List[UInt8] = [0]
    var v0 = List[Value]()
    v0.append(Value.of_u32(1))
    bad_frames.append(_header_frame(False, 2, 0, 1, empty, c0, v0))
    var c_dup: List[UInt8] = [1, 1]
    var vdup = List[Value]()
    vdup.append(Value.of_object_path("/p"))
    vdup.append(Value.of_object_path("/p"))
    bad_frames.append(_header_frame(False, 4, 0, 1, empty, c_dup, vdup))
    var c_200: List[UInt8] = [200, 200]
    var v_200 = List[Value]()
    v_200.append(Value.of_u32(1))
    v_200.append(Value.of_u32(2))
    bad_frames.append(_header_frame(False, 4, 0, 1, empty, c_200, v_200))
    var c5 = _codes1(5)
    var v5 = _vals1(Value.of_u32(0))
    bad_frames.append(_header_frame(False, 2, 0, 1, empty, c5, v5))
    var c1s = _codes1(1)
    var v1s = _vals1(Value.of_str("/p"))
    bad_frames.append(_header_frame(False, 4, 0, 1, empty, c1s, v1s))
    var c1v = _codes1(1)
    var v1v = _vals1(Value.of_variant(Value.of_object_path("/p")))
    bad_frames.append(_header_frame(False, 4, 0, 1, empty, c1v, v1v))
    var c3v = _codes1(3)
    var v3v = _vals1(Value.of_variant(Value.of_str("Ping")))
    bad_frames.append(_header_frame(False, 4, 0, 1, empty, c3v, v3v))
    var c5v = _codes1(5)
    var v5v = _vals1(Value.of_variant(Value.of_u32(7)))
    bad_frames.append(_header_frame(False, 2, 0, 1, empty, c5v, v5v))
    var c8v = _codes1(8)
    var v8v = _vals1(Value.of_variant(Value.of_signature("")))
    bad_frames.append(_header_frame(False, 4, 0, 1, empty, c8v, v8v))
    for bad in bad_frames:
        var ok = True
        try:
            _ = parse_header_checked(bad)
        except:
            ok = False
        assert_false(ok)
        assert_false(_parse_ok(bad))

    var cv: List[UInt8] = [5, 200]
    var vv = List[Value]()
    vv.append(Value.of_u32(7))
    vv.append(Value.of_u32(1))
    var valid = _header_frame(False, 2, 0, 1, empty, cv, vv)
    assert_equal(Int(Message.from_wire(valid, List[Int32]()).header.reply_serial.value()), 7)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
