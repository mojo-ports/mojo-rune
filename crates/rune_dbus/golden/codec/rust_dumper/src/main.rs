// Scratch dumper: prints the D-Bus codec results for the fixed fixtures in golden/codec.
use std::collections::BTreeMap;
use rune_dbus::{Decoder, EncodedBody, Message, MessageFlags, MessageType, ObjectPath, Signature, Value, Error};

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{:02x}", x)).collect()
}

fn canon(v: &Value, out: &mut String) {
    match v {
        Value::U8(x) => out.push_str(&format!("y:{x}")),
        Value::Bool(x) => out.push_str(&format!("b:{x}")),
        Value::I16(x) => out.push_str(&format!("n:{x}")),
        Value::U16(x) => out.push_str(&format!("q:{x}")),
        Value::I32(x) => out.push_str(&format!("i:{x}")),
        Value::U32(x) => out.push_str(&format!("u:{x}")),
        Value::I64(x) => out.push_str(&format!("x:{x}")),
        Value::U64(x) => out.push_str(&format!("t:{x}")),
        Value::F64(x) => out.push_str(&format!("d:{:016x}", x.to_bits())),
        Value::Str(s) => out.push_str(&format!("s:\"{s}\"")),
        Value::ObjectPath(p) => out.push_str(&format!("o:\"{}\"", p.as_str())),
        Value::Signature(s) => out.push_str(&format!("g:\"{}\"", s.as_str())),
        Value::Bytes(b) => out.push_str(&format!("ay:[{}]", hex(b))),
        Value::Array(sig, items) => {
            out.push_str(&format!("A<{}>[", sig.as_str()));
            for (i, it) in items.iter().enumerate() {
                if i > 0 { out.push(','); }
                canon(it, out);
            }
            out.push(']');
        }
        Value::Struct(fields) => {
            out.push('(');
            for (i, f) in fields.iter().enumerate() {
                if i > 0 { out.push(','); }
                canon(f, out);
            }
            out.push(')');
        }
        Value::Dict(ks, vs, entries) => {
            out.push_str(&format!("D<{},{}>{{", ks.as_str(), vs.as_str()));
            for (i, (k, v)) in entries.iter().enumerate() {
                if i > 0 { out.push(','); }
                canon(k, out);
                out.push_str("=>");
                canon(v, out);
            }
            out.push('}');
        }
        Value::Variant(inner) => {
            out.push_str("v<");
            canon(inner, out);
            out.push('>');
        }
        #[allow(unreachable_patterns)]
        _ => out.push_str("?"),
    }
}

fn type_name(t: MessageType) -> &'static str {
    match t {
        MessageType::MethodCall => "method_call",
        MessageType::MethodReturn => "method_return",
        MessageType::Error => "error",
        MessageType::Signal => "signal",
    }
}

fn opt(s: &Option<String>) -> String {
    match s {
        Some(v) => format!("\"{v}\""),
        None => "-".to_string(),
    }
}

fn header_text(m: &Message) -> String {
    let h = &m.header;
    format!(
        "hdr type={} flags={} serial={} path={} iface={} member={} err={} reply={} dest={} sender={} sig=\"{}\" fds={}",
        type_name(h.msg_type),
        h.flags.0,
        h.serial,
        h.path.as_ref().map(|p| format!("\"{}\"", p.as_str())).unwrap_or("-".into()),
        opt(&h.interface),
        opt(&h.member),
        opt(&h.error_name),
        h.reply_serial.map(|r| r.to_string()).unwrap_or("-".into()),
        opt(&h.destination),
        opt(&h.sender),
        h.signature.as_str(),
        h.unix_fds,
    )
}

fn decode_body_text(m: &Message) -> String {
    let mut out = String::new();
    let mut dec = m.decoder();
    for ty in m.header.signature.complete_types() {
        match dec.decode_value_with_sig(ty) {
            Ok(v) => {
                out.push_str("val ");
                canon(&v, &mut out);
                out.push('\n');
            }
            Err(_) => {
                out.push_str("val ERR\n");
                return out;
            }
        }
    }
    if dec.remaining() != 0 {
        out.push_str("val TRAILING\n");
    }
    out
}

fn enc_case(name: &str, res: Result<EncodedBody, Error>, out: &mut String) {
    out.push_str(&format!("== {name}\n"));
    match res {
        Ok(b) => {
            out.push_str(&format!("sig \"{}\"\n", b.signature.as_str()));
            out.push_str(&format!("body {}\n", hex(&b.bytes)));
        }
        Err(e) => out.push_str(&format!("ERR {}\n", err_kind(&e))),
    }
}

fn err_kind(e: &Error) -> &'static str {
    match e {
        Error::Protocol(_) => "protocol",
        _ => "other",
    }
}

fn msg_case(name: &str, res: Result<Message, Error>, out: &mut String) {
    out.push_str(&format!("== {name}\n"));
    match res {
        Ok(m) => {
            let wire = match m.to_wire_bytes() {
                Ok(w) => w,
                Err(e) => {
                    out.push_str(&format!("ERR wire {}\n", err_kind(&e)));
                    return;
                }
            };
            out.push_str(&format!("wire {}\n", hex(&wire)));
            let back = Message::from_wire(&wire, Vec::new(), false).unwrap();
            out.push_str(&header_text(&back));
            out.push('\n');
            out.push_str(&decode_body_text(&back));
        }
        Err(e) => out.push_str(&format!("ERR {}\n", err_kind(&e))),
    }
}

fn decode_raw(name: &str, bytes: &[u8], out: &mut String) {
    out.push_str(&format!("== {name}\n"));
    match Message::from_wire(bytes, Vec::new(), false) {
        Ok(m) => {
            out.push_str(&header_text(&m));
            out.push('\n');
            out.push_str(&decode_body_text(&m));
        }
        Err(e) => out.push_str(&format!("ERR {}\n", err_kind(&e))),
    }
}

fn main() {
    let mut out = String::new();
    let p = |s: &'static str| ObjectPath::from_static(s);
    let sig = |s: &'static str| Signature::from_static(s);
    let _ = sig;

    enc_case("empty", EncodedBody::encode(&()), &mut out);
    enc_case("scalars_a", EncodedBody::encode(&(1u8, true, -2i16, 3u16)), &mut out);
    enc_case("scalars_b", EncodedBody::encode(&(-4i32, 5u32, -6i64, 7u64, 0.5f64)), &mut out);
    enc_case("big_ints", EncodedBody::encode(&(u64::MAX, i64::MIN, -1.5e300f64)), &mut out);
    enc_case("strings", EncodedBody::encode(&("hello", p("/a/b"), Signature::from_static("a{sv}"))), &mut out);
    enc_case("unicode_str", EncodedBody::encode(&("caf\u{e9} \u{65e5}\u{672c}", "")), &mut out);
    enc_case("vec_string", EncodedBody::encode(&(vec!["a".to_string(), "bc".to_string()],)), &mut out);
    enc_case("vec_u32_empty", EncodedBody::encode(&(Vec::<u32>::new(),)), &mut out);
    enc_case("bytes", EncodedBody::encode(&(vec![1u8, 2, 3],)), &mut out);
    enc_case("struct_nested", EncodedBody::encode(&((1u8, "x", (2u32, -3i64)),)), &mut out);
    enc_case("array_structs", EncodedBody::encode(&(vec![(1u32, "one".to_string()), (2u32, "two".to_string())],)), &mut out);
    let mut d1: BTreeMap<String, Value> = BTreeMap::new();
    d1.insert("a".into(), Value::U32(1));
    d1.insert("b".into(), Value::Str("x".into()));
    enc_case("dict_sv", EncodedBody::encode(&(d1.clone(),)), &mut out);
    let mut d2: BTreeMap<String, u32> = BTreeMap::new();
    d2.insert("k".into(), 9);
    enc_case("dict_su", EncodedBody::encode(&(d2,)), &mut out);
    enc_case("variant_arg", EncodedBody::encode(&(Value::Str("hi".into()),)), &mut out);
    enc_case(
        "variant_double",
        EncodedBody::encode(&(Value::Variant(Box::new(Value::Struct(vec![Value::U8(1), Value::F64(0.25)]))),)),
        &mut out,
    );
    let mut d3: BTreeMap<String, Value> = BTreeMap::new();
    d3.insert("n".into(), Value::Struct(vec![Value::F64(0.5), Value::Bool(true)]));
    d3.insert("arr".into(), Value::Array(Signature::from_static("s"), vec![Value::Str("x".into())]));
    enc_case("dict_nested", EncodedBody::encode(&(d3,)), &mut out);
    let vv: Vec<Value> = vec![Value::U8(1), Value::Str("x".into())];
    enc_case("vec_value", EncodedBody::encode(&(vv,)), &mut out);
    enc_case("bools", EncodedBody::encode(&(true, false)), &mut out);
    enc_case(
        "empty_containers",
        EncodedBody::encode(&(Vec::<String>::new(), BTreeMap::<String, u32>::new(), Vec::<u8>::new())),
        &mut out,
    );
    let mut bad_key: BTreeMap<(u8, u8), u32> = BTreeMap::new();
    let _ = &mut bad_key;
    enc_case("err_dict_key", EncodedBody::encode(&(bad_key,)), &mut out);
    enc_case("err_empty_struct", EncodedBody::encode(&(Value::Struct(vec![]),)), &mut out);

    msg_case(
        "msg_signal",
        Message::signal(7, Some(":1.5"), "/org/x", "org.x.If", "Changed", &(1u32, "s")),
        &mut out,
    );
    msg_case(
        "msg_method_call",
        Message::method_call(8, Some("dest"), "/p", Some("i.f"), "M", MessageFlags::NO_REPLY_EXPECTED, &(vec!["a".to_string()],)),
        &mut out,
    );
    msg_case("msg_error", Message::error_reply(9, 8, Some(":1.2"), "org.freedesktop.DBus.Error.Failed", "boom"), &mut out);
    msg_case("msg_error_empty", Message::error_reply(9, 8, None, "org.freedesktop.DBus.Error.Failed", ""), &mut out);
    msg_case(
        "msg_return",
        EncodedBody::encode(&(true,)).map(|b| Message::method_return_encoded(10, 8, None, b)),
        &mut out,
    );
    msg_case("msg_empty_body", Message::signal(11, None, "/e", "e.e.E", "Empty", &()), &mut out);
    msg_case("err_signal_bad_path", Message::signal(12, None, "bad/", "a.b", "C", &(1u8,)), &mut out);

    // Decode-only fixtures: raw frames (hex) built by the message cases above, plus malformed frames.
    let good = Message::signal(7, Some(":1.5"), "/org/x", "org.x.If", "Changed", &(1u32, "s"))
        .unwrap()
        .to_wire_bytes()
        .unwrap();
    decode_raw("raw_good", &good, &mut out);
    let mut trunc = good.clone();
    trunc.truncate(good.len() - 1);
    decode_raw("raw_truncated", &trunc, &mut out);
    let mut trailing = good.clone();
    trailing.push(0);
    decode_raw("raw_trailing", &trailing, &mut out);
    let mut be_serial = good.clone();
    be_serial[8..12].copy_from_slice(&0u32.to_le_bytes());
    decode_raw("raw_serial_zero", &be_serial, &mut out);
    let mut bad_endian = good.clone();
    bad_endian[0] = b'X';
    decode_raw("raw_bad_endian", &bad_endian, &mut out);
    let mut bad_ver = good.clone();
    bad_ver[3] = 2;
    decode_raw("raw_bad_version", &bad_ver, &mut out);
    let mut bad_type = good.clone();
    bad_type[1] = 9;
    decode_raw("raw_bad_type", &bad_type, &mut out);

    print!("{out}");
}
