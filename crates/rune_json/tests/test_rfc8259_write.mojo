# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/tests/rfc8259.rs (writer and value tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Writer round-trips, bit-exact floats, fixtures, value equality and writer state errors.

Deviations: the `Debug` formatting assertions are not ported (no Debug impl); the 20,000-deep
thread-stack test is replaced by a 2,000-deep tree (recursive Mojo code); the invalid-indent
panics cannot be caught in Mojo (`abort`), so only the valid indents are exercised.
"""

from std.math import inf, nan
from std.memory import bitcast
from std.testing import TestSuite
from rune_json.cursor import node_to_value
from rune_json.encode import write_escaped_str
from rune_json.error import JsonError, JsonErrorKind
from rune_json.parser import ParseOptions, parse_with
from rune_json.tape import Kind
from rune_json.value import Value
from rune_json.writer import JsonWriter, node_to_string, node_to_string_pretty, to_string, to_string_pretty


def bs(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error(msg)


def parse_owned(s: String) raises -> Value:
    var t = parse_with(bs(s), ParseOptions())
    return node_to_value(t, 0)


def parse_owned_with(s: String, opts: ParseOptions) raises -> Value:
    var t = parse_with(bs(s), opts)
    return node_to_value(t, 0)


def read_file(path: String) raises -> String:
    return open(path, "r").read()


def err_text(s: String) -> String:
    try:
        _ = parse_with(bs(s), ParseOptions())
        return "no error"
    except e:
        return e.describe()


def writer_err(f: Float64) -> Optional[JsonError]:
    try:
        _ = to_string(Value.float(f))
        return None
    except e:
        return Optional[JsonError](e)


def test_writer_compact_pretty_roundtrip_and_errors() raises:
    var keys = List[String]()
    var items = List[Value]()
    keys.append("z")
    items.append(Value.null())
    keys.append("a")
    items.append(Value.boolean(True))
    keys.append("b")
    items.append(Value.boolean(False))
    keys.append("i")
    items.append(Value.int(-9223372036854775807 - 1))
    keys.append("u")
    items.append(Value.uint(UInt64(18446744073709551615)))
    keys.append("s")
    items.append(Value.string("line1\nline2\t\"\\/\x00\x1f🚀"))
    keys.append("empty_arr")
    items.append(Value.array(List[Value]()))
    keys.append("empty_obj")
    items.append(Value.object(List[String](), List[Value]()))
    keys.append("arr")
    var arr_items = List[Value]()
    arr_items.append(Value.int(1))
    arr_items.append(Value.float(1.0))
    arr_items.append(Value.float(-0.0))
    items.append(Value.array(arr_items^))
    var value = Value.object(keys^, items^)

    check(value.len() == 9, "len 9")
    check(value.get("a").value().as_bool().value(), "a is true")
    check(value.get("arr").value().index(0).value().as_i64().value() == 1, "arr[0]")

    var compact = to_string(value)
    check("\\u0000\\u001f🚀" in compact, "control chars escaped")
    var reparsed = parse_owned(compact)
    check(reparsed == value, "reparse equals value")
    # -0.0 sign survives round-trip.
    var neg = reparsed.get("arr").value().index(2).value().as_f64().value()
    check((bitcast[DType.uint64](neg) >> 63) != 0, "-0.0 sign")
    # Node serialization matches Value serialization.
    var doc = parse_with(bs(compact), ParseOptions())
    check(node_to_string(doc, 0) == compact, "node compact equals value compact")
    var pretty = to_string_pretty(value)
    check(node_to_string_pretty(doc, 0) == pretty, "node pretty equals value pretty")
    check('"empty_arr": []' in pretty, "empty array pretty")
    check('"empty_obj": {}' in pretty, "empty object pretty")
    check(parse_owned(pretty) == value, "pretty reparse")

    # Custom indentation and streaming.
    var w = JsonWriter("\t", True)
    w.begin_object()
    w.field_str("k", "v")
    w.field_i64("n", -42)
    w.field_u64("u", 7)
    w.field_bool("ok", True)
    w.field_null("none")
    w.field_f64("f", 2.0)
    w.end_object()
    var text = w.finish()
    check(text.startswith('{\n\t"k": "v",'), "tab indent start")
    check('\t"f": 2.0\n}' in text, "tab indent end")

    # Bit-exact float round-trip across the IEEE-754 range.
    var floats = List[Float64]()
    floats.append(0.0)
    floats.append(-0.0)
    floats.append(1.0)
    floats.append(-1.0)
    floats.append(0.5)
    floats.append(0.1)
    floats.append(1e-4)
    floats.append(1e-5)
    floats.append(1e19)
    floats.append(1e20)
    floats.append(1e21)
    floats.append(Float64("1.7976931348623157e308"))
    floats.append(-Float64("1.7976931348623157e308"))
    floats.append(Float64("2.2250738585072014e-308"))
    floats.append(Float64("2.220446049250313e-16"))
    floats.append(Float64("5e-324"))
    floats.append(Float64("3.141592653589793"))
    floats.append(-Float64("2.718281828459045"))
    for f in floats:
        var s = to_string(Value.float(f))
        var parsed = parse_with(bs(s), ParseOptions())
        check(node_to_value(parsed, 0).kind() == Kind.Float, s + " float kind")
        var got = node_to_value(parsed, 0).as_f64().value()
        check(bitcast[DType.uint64](got) == bitcast[DType.uint64](f), s + " bits")

    # All RFC 8259 control characters U+0000..=U+001F round-trip cleanly.
    var all_ctrl = String()
    for c in range(0x20):
        all_ctrl += String(chr(c))
    var encoded_ctrl = to_string(Value.string(all_ctrl))
    check(parse_owned(encoded_ctrl).as_str().value() == all_ctrl, "control round trip")
    var direct = String()
    write_escaped_str(direct, 'a"b\\c')
    check(direct == '"a\\"b\\\\c"', "direct escape")

    # Value constructors and JsonError text.
    check(Value.from_u64(42) == Value.int(42), "from_u64 small")
    check(Value.from_u64(UInt64(18446744073709551615)) == Value.uint(UInt64(18446744073709551615)), "from_u64 max")
    check("line 1, column 1" in err_text("nope"), "error text")

    # Non-finite floats rejected without leaving dangling keys.
    var bad_floats = List[Float64]()
    bad_floats.append(nan[DType.float64]())
    bad_floats.append(inf[DType.float64]())
    bad_floats.append(-inf[DType.float64]())
    for bad in bad_floats:
        var we = writer_err(bad)
        check(we.__bool__() and we.value().kind == JsonErrorKind.NonFiniteFloat, "non-finite value")
        var w2 = JsonWriter.compact()
        w2.begin_object()
        var field_failed = False
        try:
            w2.field_f64("bad", bad)
        except e:
            field_failed = e.kind == JsonErrorKind.NonFiniteFloat
        check(field_failed, "field_f64 non-finite")
        w2.end_object()
        check(w2.finish() == "{}", "object stays empty")

    # Invalid writer states.
    var w3 = JsonWriter.compact()
    var key_failed = False
    try:
        w3.key("x")
    except e:
        key_failed = e.kind == JsonErrorKind.InvalidWriterState
    check(key_failed, "key at root")
    w3.null()
    var null_failed = False
    try:
        w3.null()
    except e:
        null_failed = e.kind == JsonErrorKind.InvalidWriterState
    check(null_failed, "second root value")
    check(w3.finish() == "null", "root null finished")

    var w4 = JsonWriter.compact()
    w4.begin_array()
    var f2 = False
    try:
        w4.field_f64("x", nan[DType.float64]())
    except e:
        f2 = e.kind == JsonErrorKind.InvalidWriterState
    check(f2, "field in array")
    var f3 = False
    try:
        w4.end_object()
    except e:
        f3 = e.kind == JsonErrorKind.InvalidWriterState
    check(f3, "end_object in array")
    var f4 = False
    try:
        _ = w4.finish()
    except e:
        f4 = e.kind == JsonErrorKind.InvalidWriterState
    check(f4, "finish while open")

    var w5 = JsonWriter.compact()
    var f5 = False
    try:
        _ = w5.finish()
    except e:
        f5 = e.kind == JsonErrorKind.InvalidWriterState
    check(f5, "finish with nothing written")

    # Writer container stack spills cleanly past the inline depth.
    var w6 = JsonWriter.compact()
    for i in range(200):
        if i % 2 == 0:
            w6.begin_array()
        else:
            w6.begin_object()
            w6.key("x")
    w6.i64(1)
    for j in range(200):
        var i = 199 - j
        if i % 2 == 0:
            w6.end_array()
        else:
            w6.end_object()
    var deep_out = w6.finish()
    var deep_val = parse_owned_with(deep_out, ParseOptions().with_max_depth(200))
    check(to_string(deep_val) == deep_out, "deep writer round trip")


def test_workspace_fixtures_and_lottie_roundtrip() raises:
    var fixtures = List[String]()
    fixtures.append("upstream/src/crates/rune/examples/expressive_press.json")
    fixtures.append("upstream/src/scripts/menu.json")
    fixtures.append("upstream/src/crates/rune-kit/tests/a11y/golden/buttons.json")
    for path in fixtures:
        var src = read_file(path)
        var doc = parse_with(bs(src), ParseOptions().with_reject_duplicate_keys(True))
        var v1 = node_to_value(doc, 0)
        var compact = to_string(v1)
        var v2 = parse_owned_with(compact, ParseOptions().with_reject_duplicate_keys(True))
        check(v1 == v2, path + " mismatch")

    var lottie = """{
        "v": "5.12.2",
        "fr": 60,
        "ip": 0,
        "op": 120,
        "w": 512,
        "h": 512,
        "nm": "spinner\\u2014accent",
        "ddd": 0,
        "assets": [],
        "layers": [
            {
                "ty": 4,
                "nm": "ring",
                "ks": {
                    "o": {"a": 0, "k": 100},
                    "r": {"a": 1, "k": [{"t": 0, "s": [0]}, {"t": 120, "s": [360]}]}
                },
                "shapes": [{"ty": "el", "p": {"k": [0, 0]}, "s": {"k": [120, 120]}}]
            }
        ]
    }"""
    var doc = parse_with(bs(lottie), ParseOptions().with_reject_duplicate_keys(True))
    var root = node_to_value(doc, 0)
    check(root.get("v").value().as_str().value() == "5.12.2", "lottie v")
    check(root.get("nm").value().as_str().value() == "spinner—accent", "lottie nm")
    var layers = root.get("layers").value().copy()
    var ring = layers.index(0).value().copy()
    check(ring.get("nm").value().as_str().value() == "ring", "ring nm")
    var end_angle = ring.get("ks").value().get("r").value().get("k").value().index(1).value().get("s").value().index(0).value().copy()
    check(end_angle.as_i64().value() == 360, "end angle 360")


def test_value_equality_semantics() raises:
    var sample_keys = List[String]()
    sample_keys.append("a")
    sample_keys.append("b")
    var sample_items = List[Value]()
    var a_items = List[Value]()
    a_items.append(Value.int(1))
    a_items.append(Value.object(List[String](), List[Value]()))
    sample_items.append(Value.array(a_items^))
    sample_items.append(Value.null())
    var sample = Value.object(sample_keys^, sample_items^)
    check(sample.get("b").value().is_null(), "sample b null")

    check(Value.float(-0.0) == Value.float(0.0), "-0.0 == 0.0")
    check(not (Value.float(nan[DType.float64]()) == Value.float(nan[DType.float64]())), "NaN != NaN")
    check(Value.int(1) == Value.uint(1), "Int(1) == Uint(1)")
    check(Value.uint(1) == Value.int(1), "Uint(1) == Int(1)")
    check(not (Value.int(-1) == Value.uint(UInt64(18446744073709551615))), "Int(-1) != Uint(MAX)")
    check(Value.int(9223372036854775807) == Value.uint(UInt64(9223372036854775807)), "i64 max == u64")
    check(not (Value.float(1.0) == Value.int(1)), "Float(1.0) != Int(1)")

    var k1 = List[String]()
    k1.append("a")
    k1.append("b")
    var i1 = List[Value]()
    i1.append(Value.int(1))
    i1.append(Value.int(2))
    var k2 = List[String]()
    k2.append("b")
    k2.append("a")
    var i2 = List[Value]()
    i2.append(Value.int(2))
    i2.append(Value.int(1))
    var o1 = Value.object(k1^, i1^)
    var o2 = Value.object(k2^, i2^)
    check(not (o1 == o2), "object order matters")

    # Deep trees (recursive here; upstream used a 512 KiB thread with 20,000 levels).
    var deep = Value.int(42)
    var diff = Value.int(99)
    for i in range(2000):
        if i % 2 == 0:
            var da = List[Value]()
            da.append(deep^)
            deep = Value.array(da^)
            var xa = List[Value]()
            xa.append(diff^)
            diff = Value.array(xa^)
        else:
            var dk = List[String]()
            dk.append("k")
            var di = List[Value]()
            di.append(deep^)
            deep = Value.object(dk^, di^)
            var xk = List[String]()
            xk.append("k")
            var xi = List[Value]()
            xi.append(diff^)
            diff = Value.object(xk^, xi^)
    var cloned = deep.copy()
    check(deep == cloned, "deep clone equal")
    check(not (deep == diff), "deep differs")
    var ds = to_string(deep)
    check("42" in ds, "deep contains 42")
    var dj = String()
    for _ in range(2000):
        dj += "["
    for _ in range(2000):
        dj += "]"
    var parsed = parse_owned_with(dj, ParseOptions().with_max_depth(2000))
    check(parsed == parsed.copy(), "parsed deep equal")


def test_writer_indent_variants() raises:
    var indents = List[String]()
    indents.append("")
    indents.append(" ")
    indents.append("  ")
    indents.append("\t")
    indents.append("\r\n\t ")
    for good in indents:
        var w = JsonWriter(good, good != "")
        w.begin_array()
        w.i64(1)
        w.end_array()
        var out = w.finish()
        var one = List[Value]()
        one.append(Value.int(1))
        check(parse_owned(out) == Value.array(one^), "indent round trip")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
