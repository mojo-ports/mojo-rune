# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/encode.rs, decode.rs, message.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the D-Bus codec results for the fixed fixtures, in the same text format as
the scratch Rust dumper (golden/codec/rust_dumper/src/main.rs). Diff the two outputs.

Fixture mapping (Rust typed argument -> Mojo Value argument):
- scalar, string, Vec<String>, tuple, struct arguments: the same wire type as a raw Value.
- a Rust `Value` argument (signature `v`) -> `Value.of_variant(...)`.
- Rust BTreeMap<String, Value> -> Value.of_dict("s", "v", ...); Vec<Value> -> Value.of_array("v", ...).
Each case prints `== name`, then either `sig`/`body` (encode), `wire`/`hdr`/`val` (message round
trip), or `ERR protocol` (any raised error; the Rust side prints the same for protocol errors)."""

from std.memory import bitcast
from rune_dbus.names import ObjectPath, Signature, bytes_of
from rune_dbus.value import Value, ValueKind
from rune_dbus.encode import EncodedBody, encode_body
from rune_dbus.decode import Decoder
from rune_dbus.message import Message, MessageType, FLAG_NO_REPLY_EXPECTED


def hex_of(b: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    for x in b:
        out += digits[byte=Int(x >> 4)]
        out += digits[byte=Int(x & 15)]
    return out^


def hex16(v: UInt64) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var k = 60
    while k >= 0:
        out += digits[byte=Int((v >> UInt64(k)) & 15)]
        k -= 4
    return out^


def canon(v: Value) -> String:
    var k = v.kind
    if k == ValueKind.U8 or k == ValueKind.U16 or k == ValueKind.U32 or k == ValueKind.U64:
        var tag = "y" if k == ValueKind.U8 else ("q" if k == ValueKind.U16 else ("u" if k == ValueKind.U32 else "t"))
        return tag + ":" + String(v.u)
    if k == ValueKind.Bool:
        return "b:" + ("true" if v.u != 0 else "false")
    if k == ValueKind.I16 or k == ValueKind.I32 or k == ValueKind.I64:
        var tag = "n" if k == ValueKind.I16 else ("i" if k == ValueKind.I32 else "x")
        return tag + ":" + String(v.i)
    if k == ValueKind.F64:
        return "d:" + hex16(bitcast[DType.uint64](v.f))
    if k == ValueKind.Str:
        return "s:\"" + v.s + "\""
    if k == ValueKind.ObjectPath:
        return "o:\"" + v.s + "\""
    if k == ValueKind.Signature:
        return "g:\"" + v.s + "\""
    if k == ValueKind.Bytes:
        return "ay:[" + hex_of(v.bytes) + "]"
    if k == ValueKind.Array:
        var out = "A<" + v.sig_a + ">["
        for i in range(len(v.items)):
            if i > 0:
                out += ","
            out += canon(v.items[i])
        return out + "]"
    if k == ValueKind.Struct:
        var out = "("
        for i in range(len(v.items)):
            if i > 0:
                out += ","
            out += canon(v.items[i])
        return out + ")"
    if k == ValueKind.Dict:
        var out = "D<" + v.sig_a + "," + v.sig_b + ">{"
        for i in range(len(v.items)):
            if i > 0:
                out += ","
            out += canon(v.items[i]) + "=>" + canon(v.vals[i])
        return out + "}"
    if k == ValueKind.Variant:
        return "v<" + canon(v.items[0]) + ">"
    return "?"


def type_name(t: MessageType) -> String:
    if t == MessageType.MethodCall:
        return "method_call"
    if t == MessageType.MethodReturn:
        return "method_return"
    if t == MessageType.Error:
        return "error"
    return "signal"


def quoted_or_dash(s: Optional[String]) -> String:
    if s:
        return "\"" + s.value() + "\""
    return "-"


def header_text(m: Message) -> String:
    var h = m.header.copy()
    var reply = "-"
    if h.reply_serial:
        reply = String(Int(h.reply_serial.value()))
    return (
        "hdr type=" + type_name(h.msg_type)
        + " flags=" + String(Int(h.flags))
        + " serial=" + String(Int(h.serial))
        + " path=" + quoted_or_dash(h.path)
        + " iface=" + quoted_or_dash(h.interface)
        + " member=" + quoted_or_dash(h.member)
        + " err=" + quoted_or_dash(h.error_name)
        + " reply=" + reply
        + " dest=" + quoted_or_dash(h.destination)
        + " sender=" + quoted_or_dash(h.sender)
        + " sig=\"" + h.signature + "\""
        + " fds=" + String(Int(h.unix_fds))
    )


def decode_body_text(m: Message) -> String:
    var out = String()
    var types: List[String]
    try:
        types = Signature(m.header.signature.copy()).complete_types()
    except:
        return "val ERR\n"
    var dec = m.decoder()
    for ty in types:
        try:
            var v = dec.decode_value_with_sig(ty)
            out += "val " + canon(v) + "\n"
        except:
            out += "val ERR\n"
            return out^
    if dec.remaining() != 0:
        out += "val TRAILING\n"
    return out^


def enc_case(name: String, values: List[Value]) -> String:
    var out = "== " + name + "\n"
    try:
        var b = encode_body(values)
        out += "sig \"" + b.signature + "\"\n"
        out += "body " + hex_of(b.bytes) + "\n"
    except:
        out += "ERR protocol\n"
    return out^


def msg_round_trip(name: String, msg: Message) -> String:
    var out = "== " + name + "\n"
    try:
        var wire = msg.to_wire_bytes()
        out += "wire " + hex_of(wire) + "\n"
        var back = Message.from_wire(wire, List[Int32]())
        out += header_text(back) + "\n"
        out += decode_body_text(back)
    except:
        out += "ERR protocol\n"
    return out^


def raw_case(name: String, raw: List[UInt8]) -> String:
    var out = "== " + name + "\n"
    try:
        var m = Message.from_wire(raw, List[Int32]())
        out += header_text(m) + "\n"
        out += decode_body_text(m)
    except:
        out += "ERR protocol\n"
    return out^


def vals1(var a: Value) -> List[Value]:
    var v = List[Value]()
    v.append(a^)
    return v^


def vals2(var a: Value, var b: Value) -> List[Value]:
    var v = List[Value]()
    v.append(a^)
    v.append(b^)
    return v^


def vals3(var a: Value, var b: Value, var c: Value) -> List[Value]:
    var v = List[Value]()
    v.append(a^)
    v.append(b^)
    v.append(c^)
    return v^


def vals4(var a: Value, var b: Value, var c: Value, var d: Value) -> List[Value]:
    var v = List[Value]()
    v.append(a^)
    v.append(b^)
    v.append(c^)
    v.append(d^)
    return v^


def vals5(var a: Value, var b: Value, var c: Value, var d: Value, var e: Value) -> List[Value]:
    var v = List[Value]()
    v.append(a^)
    v.append(b^)
    v.append(c^)
    v.append(d^)
    v.append(e^)
    return v^


def main() raises:
    var out = String()
    out += enc_case("empty", List[Value]())
    out += enc_case("scalars_a", vals4(Value.of_u8(1), Value.of_bool(True), Value.of_i16(-2), Value.of_u16(3)))
    out += enc_case(
        "scalars_b",
        vals5(Value.of_i32(-4), Value.of_u32(5), Value.of_i64(-6), Value.of_u64(7), Value.of_f64(0.5)),
    )
    out += enc_case(
        "big_ints",
        vals3(Value.of_u64(0xFFFF_FFFF_FFFF_FFFF), Value.of_i64(-9223372036854775808), Value.of_f64(-1.5e300)),
    )
    out += enc_case(
        "strings",
        vals3(Value.of_str("hello"), Value.of_object_path("/a/b"), Value.of_signature("a{sv}")),
    )
    out += enc_case("unicode_str", vals2(Value.of_str("caf\u00e9 \u65e5\u672c"), Value.of_str("")))
    var vs = List[Value]()
    vs.append(Value.of_str("a"))
    vs.append(Value.of_str("bc"))
    out += enc_case("vec_string", vals1(Value.of_array("s", vs^)))
    out += enc_case("vec_u32_empty", vals1(Value.of_array("u", List[Value]())))
    var bl: List[UInt8] = [1, 2, 3]
    out += enc_case("bytes", vals1(Value.of_bytes(bl^)))
    var inner_fields = List[Value]()
    inner_fields.append(Value.of_u32(2))
    inner_fields.append(Value.of_i64(-3))
    var st_fields = List[Value]()
    st_fields.append(Value.of_u8(1))
    st_fields.append(Value.of_str("x"))
    st_fields.append(Value.of_struct(inner_fields^))
    out += enc_case("struct_nested", vals1(Value.of_struct(st_fields^)))
    var sitems = List[Value]()
    var s1 = List[Value]()
    s1.append(Value.of_u32(1))
    s1.append(Value.of_str("one"))
    sitems.append(Value.of_struct(s1^))
    var s2 = List[Value]()
    s2.append(Value.of_u32(2))
    s2.append(Value.of_str("two"))
    sitems.append(Value.of_struct(s2^))
    out += enc_case("array_structs", vals1(Value.of_array("(us)", sitems^)))
    var dk = List[Value]()
    dk.append(Value.of_str("a"))
    dk.append(Value.of_str("b"))
    var dv = List[Value]()
    dv.append(Value.of_u32(1))
    dv.append(Value.of_str("x"))
    out += enc_case("dict_sv", vals1(Value.of_dict("s", "v", dk^, dv^)))
    var dk2 = List[Value]()
    dk2.append(Value.of_str("k"))
    var dv2 = List[Value]()
    dv2.append(Value.of_u32(9))
    out += enc_case("dict_su", vals1(Value.of_dict("s", "u", dk2^, dv2^)))
    out += enc_case("variant_arg", vals1(Value.of_variant(Value.of_str("hi"))))
    var dbl = List[Value]()
    dbl.append(Value.of_u8(1))
    dbl.append(Value.of_f64(0.25))
    out += enc_case("variant_double", vals1(Value.of_variant(Value.of_variant(Value.of_struct(dbl^)))))
    var dk3 = List[Value]()
    dk3.append(Value.of_str("arr"))
    dk3.append(Value.of_str("n"))
    var nst = List[Value]()
    nst.append(Value.of_f64(0.5))
    nst.append(Value.of_bool(True))
    var arr_items = List[Value]()
    arr_items.append(Value.of_str("x"))
    var dv3 = List[Value]()
    dv3.append(Value.of_array("s", arr_items^))
    dv3.append(Value.of_struct(nst^))
    out += enc_case("dict_nested", vals1(Value.of_dict("s", "v", dk3^, dv3^)))
    var vv = List[Value]()
    vv.append(Value.of_u8(1))
    vv.append(Value.of_str("x"))
    out += enc_case("vec_value", vals1(Value.of_array("v", vv^)))
    out += enc_case("bools", vals2(Value.of_bool(True), Value.of_bool(False)))
    out += enc_case(
        "empty_containers",
        vals3(
            Value.of_array("s", List[Value]()),
            Value.of_dict("s", "u", List[Value](), List[Value]()),
            Value.of_bytes(List[UInt8]()),
        ),
    )
    out += enc_case("err_dict_key", vals1(Value.of_dict("(yy)", "u", List[Value](), List[Value]())))
    var es = List[Value]()
    out += enc_case("err_empty_struct", vals1(Value.of_variant(Value.of_struct(es^))))

    var sig_args = List[Value]()
    sig_args.append(Value.of_u32(1))
    sig_args.append(Value.of_str("s"))
    out += msg_round_trip(
        "msg_signal",
        Message.signal(7, ":1.5", "/org/x", "org.x.If", "Changed", sig_args^),
    )
    var mc = List[Value]()
    var mca = List[Value]()
    mca.append(Value.of_str("a"))
    mc.append(Value.of_array("s", mca^))
    out += msg_round_trip(
        "msg_method_call",
        Message.method_call(8, "dest", "/p", "i.f", "M", FLAG_NO_REPLY_EXPECTED, mc^),
    )
    out += msg_round_trip(
        "msg_error",
        Message.error_reply(9, 8, ":1.2", "org.freedesktop.DBus.Error.Failed", "boom"),
    )
    out += msg_round_trip(
        "msg_error_empty",
        Message.error_reply(9, 8, None, "org.freedesktop.DBus.Error.Failed", ""),
    )
    var rb = List[Value]()
    rb.append(Value.of_bool(True))
    out += msg_round_trip(
        "msg_return",
        Message.method_return_encoded(10, 8, None, encode_body(rb)),
    )
    var eb = List[Value]()
    out += msg_round_trip("msg_empty_body", Message.signal(11, None, "/e", "e.e.E", "Empty", eb^))
    var one_u8 = List[Value]()
    one_u8.append(Value.of_u8(1))
    out += "== err_signal_bad_path\n"
    try:
        _ = Message.signal(12, None, "bad/", "a.b", "C", one_u8^)
        out += "unexpected ok\n"
    except:
        out += "ERR protocol\n"

    var gargs = List[Value]()
    gargs.append(Value.of_u32(1))
    gargs.append(Value.of_str("s"))
    var good = Message.signal(7, ":1.5", "/org/x", "org.x.If", "Changed", gargs^).to_wire_bytes()
    out += raw_case("raw_good", good.copy())
    var trunc = good.copy()
    _ = trunc.pop()
    out += raw_case("raw_truncated", trunc)
    var trailing = good.copy()
    trailing.append(0)
    out += raw_case("raw_trailing", trailing)
    var serial_zero = good.copy()
    serial_zero[8] = 0
    serial_zero[9] = 0
    serial_zero[10] = 0
    serial_zero[11] = 0
    out += raw_case("raw_serial_zero", serial_zero)
    var bad_endian = good.copy()
    bad_endian[0] = UInt8(ord("X"))
    out += raw_case("raw_bad_endian", bad_endian)
    var bad_ver = good.copy()
    bad_ver[3] = 2
    out += raw_case("raw_bad_version", bad_ver)
    var bad_type = good.copy()
    bad_type[1] = 9
    out += raw_case("raw_bad_type", bad_type)
    print(out, end="")
