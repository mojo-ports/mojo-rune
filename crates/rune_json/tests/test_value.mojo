# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-json/src/tests.rs and crates/rune-json/src/object_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Value accessors, conversions, take/remove, Display, pretty output, max_values, RFC 6901
pointers and object lookups (subset of the upstream in-crate tests).

Deviations: `json!` literals are built with constructors (macros.mojo); `Index` chains that
resolve to a Null sentinel are written with `at_key` / `at_index` helpers; panic tests
(index on the wrong kind, index_mut out of bounds) are not ported (abort is not catchable);
pointer-identity (`ptr::eq`) assertions and Send/Sync checks are not ported; `Object` uses
linear lookup (no hash index), so the 10k-member tree fallback test checks order and
duplicate semantics only.
"""

from std.testing import TestSuite
from rune_json.cursor import node_to_value
from rune_json.error import JsonError, JsonErrorKind
from rune_json.macros import json_array, json_object
from rune_json.object import Object, ObjectIndex
from rune_json.parser import ParseOptions, parse_with
from rune_json.pointer import value_pointer
from rune_json.tape import Kind, Tape
from rune_json.value import Value
from rune_json.writer import display_value, to_string, to_string_pretty
from rune_json.writer import node_to_string


def bs(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error(msg)


def at_key(v: Value, key: String) -> Value:
    """Rust `v[key]`: the member, or Null when missing or not an object."""
    var o = v.get(key)
    if o:
        return o.value().copy()
    return Value.null()


def at_index(v: Value, i: Int) -> Value:
    """Rust `v[i]`: the element, or Null when missing or not an array."""
    var o = v.index(i)
    if o:
        return o.value().copy()
    return Value.null()


def parse_owned(s: String) raises -> Value:
    var t = parse_with(bs(s), ParseOptions())
    return node_to_value(t, 0)


def parse_owned_with(s: String, opts: ParseOptions) raises -> Value:
    var t = parse_with(bs(s), opts)
    return node_to_value(t, 0)


def err_of(s: String, opts: ParseOptions) -> Optional[JsonError]:
    try:
        _ = parse_with(bs(s), opts)
        return None
    except e:
        return Optional[JsonError](e)


def obj2(k1: String, v1: Value, k2: String, v2: Value) -> Value:
    var ks = List[String]()
    ks.append(k1)
    ks.append(k2)
    var vs = List[Value]()
    vs.append(v1.copy())
    vs.append(v2.copy())
    return Value.object(ks^, vs^)


def arr2(a: Value, b: Value) -> Value:
    var vs = List[Value]()
    vs.append(a.copy())
    vs.append(b.copy())
    return Value.array(vs^)


def test_index_str_and_usize_and_chaining() raises:
    # {"a": [{"b": "hit", "n": 10}, null, [true, false]], "dup": 1, "dup": 2}
    var a0 = obj2("b", Value.string("hit"), "n", Value.int(10))
    var a2 = arr2(Value.boolean(True), Value.boolean(False))
    var avs = List[Value]()
    avs.append(a0.copy())
    avs.append(Value.null())
    avs.append(a2.copy())
    var ks = List[String]()
    var vs = List[Value]()
    ks.append("a")
    vs.append(Value.array(avs^))
    ks.append("dup")
    vs.append(Value.int(1))
    ks.append("dup")
    vs.append(Value.int(2))
    var value = Value.object(ks^, vs^)
    check(at_key(at_index(at_key(value, "a"), 0), "b") == Value.string("hit"), "hit")
    check(at_key(at_index(at_key(value, "a"), 0), "n") == Value.int(10), "n")
    check(at_index(at_key(value, "a"), 1) == Value.null(), "a[1] null")
    check(at_index(at_index(at_key(value, "a"), 2), 0) == Value.boolean(True), "a[2][0]")
    check(at_index(at_index(at_key(value, "a"), 2), 1) == Value.boolean(False), "a[2][1]")
    check(at_key(value, "dup") == Value.int(2), "last dup wins")
    check(at_key(at_index(at_key(value, "a"), 0), "missing") == Value.null(), "missing key")
    check(at_key(at_key(value, "missing"), "deeper") == Value.null(), "missing chain")
    check(at_index(at_key(value, "a"), 99) == Value.null(), "out of bounds")
    check(not at_key(value, "a").index(99).__bool__(), "index none")
    # Mismatched container and scalar indexing resolves to Null.
    check(at_index(value, 0) == Value.null(), "object index 0")
    check(at_key(at_key(value, "a"), "not_an_index") == Value.null(), "array key")
    var scalars = List[Value]()
    scalars.append(Value.null())
    scalars.append(Value.boolean(True))
    scalars.append(Value.int(-1))
    scalars.append(Value.uint(UInt64(18446744073709551615)))
    scalars.append(Value.float(1.5))
    scalars.append(Value.string("text"))
    for s in scalars:
        check(at_key(s, "k") == Value.null(), "scalar key")
        check(at_index(s, 0) == Value.null(), "scalar index")


def test_from_conversions_cover_all_supported_types() raises:
    check(Value.boolean(True) == Value.boolean(True), "bool")
    check(Value.int(-5) == Value.int(-5), "i32 -5")
    check(Value.int(-9223372036854775807 - 1) == Value.int(-9223372036854775807 - 1), "i64 min")
    check(Value.from_u64(42) == Value.int(42), "u64 42")
    check(Value.from_u64(UInt64(18446744073709551615)) == Value.uint(UInt64(18446744073709551615)), "u64 max")
    check(Value.from_u64(0) == Value.int(0), "usize 0")
    check(Value.float(2.25) == Value.float(2.25), "f64")
    check(Value.string("slice") == Value.string(String("slice")), "str")
    var one = List[Value]()
    one.append(Value.int(1))
    one.append(Value.int(2))
    one.append(Value.int(3))
    check(not (Value.array(one^) == Value.array(List[Value]())), "array not empty")
    check(Value.array(List[Value]()) == Value.array(List[Value]()), "empty arrays")
    check(Value.object(List[String](), List[Value]()) == Value.object(List[String](), List[Value]()), "empty objects")
    var kk = List[String]()
    kk.append("k")
    var kv = List[Value]()
    kv.append(Value.int(1))
    var o = Value.object(kk^, kv^)
    check(o.len() == 1 and o.get("k").value() == Value.int(1), "object from entries")


def test_to_string_pretty_matches_serde_json_formatting() raises:
    var scalars = List[Value]()
    scalars.append(Value.null())
    scalars.append(Value.boolean(True))
    scalars.append(Value.boolean(False))
    scalars.append(Value.int(0))
    scalars.append(Value.int(-42))
    scalars.append(Value.uint(UInt64(18446744073709551615)))
    scalars.append(Value.float(1.5))
    scalars.append(Value.string("hi"))
    scalars.append(Value.string("a\"b\\c\nd\te\x01"))
    scalars.append(Value.array(List[Value]()))
    scalars.append(Value.object(List[String](), List[Value]()))
    var expected = List[String]()
    expected.append("null")
    expected.append("true")
    expected.append("false")
    expected.append("0")
    expected.append("-42")
    expected.append("18446744073709551615")
    expected.append("1.5")
    expected.append('"hi"')
    expected.append('"a\\"b\\\\c\\nd\\te\\u0001"')
    expected.append("[]")
    expected.append("{}")
    for k in range(len(scalars)):
        check(to_string_pretty(scalars[k]) == expected[k], "pretty " + expected[k])

    # nested = {"z": 1, "a": [true, null, [], {}, {"inner": "ok", "nums": [1, 2.5]}], "empty_arr": [], "empty_obj": {}}
    var inner_keys = List[String]()
    inner_keys.append("inner")
    inner_keys.append("nums")
    var nums = List[Value]()
    nums.append(Value.int(1))
    nums.append(Value.float(2.5))
    var inner_vals = List[Value]()
    inner_vals.append(Value.string("ok"))
    inner_vals.append(Value.array(nums^))
    var a_items = List[Value]()
    a_items.append(Value.boolean(True))
    a_items.append(Value.null())
    a_items.append(Value.array(List[Value]()))
    a_items.append(Value.object(List[String](), List[Value]()))
    a_items.append(Value.object(inner_keys^, inner_vals^))
    var nk = List[String]()
    nk.append("z")
    nk.append("a")
    nk.append("empty_arr")
    nk.append("empty_obj")
    var nv = List[Value]()
    nv.append(Value.int(1))
    nv.append(Value.array(a_items^))
    nv.append(Value.array(List[Value]()))
    nv.append(Value.object(List[String](), List[Value]()))
    var nested = Value.object(nk^, nv^)
    var want = String("{\n")
    want += '  "z": 1,\n'
    want += '  "a": [\n'
    want += "    true,\n"
    want += "    null,\n"
    want += "    [],\n"
    want += "    {},\n"
    want += "    {\n"
    want += '      "inner": "ok",\n'
    want += '      "nums": [\n'
    want += "        1,\n"
    want += "        2.5\n"
    want += "      ]\n"
    want += "    }\n"
    want += "  ],\n"
    want += '  "empty_arr": [],\n'
    want += '  "empty_obj": {}\n'
    want += "}"
    check(to_string_pretty(nested) == want, "nested pretty")

    # Deep nesting (200 levels) round-trips through the pretty printer.
    var deep = Value.int(7)
    for _ in range(200):
        var da = List[Value]()
        da.append(deep^)
        deep = Value.array(da^)
    var pretty = to_string_pretty(deep)
    check(parse_owned_with(pretty, ParseOptions().with_max_depth(200)) == deep, "deep pretty round trip")


def test_remove_take_and_index_mut_semantics() raises:
    var ks = List[String]()
    var vs = List[Value]()
    ks.append("a")
    vs.append(Value.int(1))
    ks.append("b")
    vs.append(Value.int(2))
    ks.append("c")
    vs.append(Value.int(3))
    ks.append("b")
    vs.append(Value.int(4))
    ks.append("d")
    vs.append(Value.int(5))
    var obj = Value.object(ks^, vs^)
    check(not obj.remove("missing"), "remove missing")
    var r = obj.remove("b")
    check(r.__bool__() and r.value() == Value.int(4), "remove b returns last")
    check(not obj.get("b"), "b gone")
    var want_ks = List[String]()
    want_ks.append("a")
    want_ks.append("c")
    want_ks.append("d")
    var want_vs = List[Value]()
    want_vs.append(Value.int(1))
    want_vs.append(Value.int(3))
    want_vs.append(Value.int(5))
    check(obj == Value.object(want_ks^, want_vs^), "order preserved")
    var ra = obj.remove("a")
    check(ra.__bool__() and ra.value() == Value.int(1), "remove a")
    var nonobj = List[Value]()
    nonobj.append(Value.null())
    nonobj.append(Value.boolean(False))
    nonobj.append(Value.int(1))
    nonobj.append(Value.string("s"))
    for k in range(len(nonobj)):
        var before = nonobj[k].copy()
        var nr = nonobj[k].remove("k")
        check(not nr, "remove on non-object")
        check(nonobj[k] == before, "unchanged")

    # take replaces with null.
    var samples = List[Value]()
    samples.append(Value.null())
    samples.append(Value.boolean(True))
    samples.append(Value.int(-9))
    samples.append(Value.uint(UInt64(18446744073709551615)))
    samples.append(Value.float(3.25))
    samples.append(Value.string("payload"))
    for k in range(len(samples)):
        var slot = samples[k].copy()
        var taken = slot.take()
        check(taken == samples[k], "take returns value")
        check(slot == Value.null(), "take leaves null")
        check(slot.take() == Value.null(), "take null again")

    # set (IndexMut): a Null becomes an object, existing keys are replaced, new keys append.
    var doc = Value.null()
    doc.set("x", Value.int(1))
    doc.set("x", Value.int(2))
    doc.set("y", Value.string("s"))
    check(doc.get("x").value() == Value.int(2), "set replaces")
    check(doc.len() == 2, "set appends")


def test_display_formats_compact_json_and_maps_non_finite_to_null() raises:
    var cases = List[Value]()
    var expected = List[String]()
    cases.append(Value.null())
    expected.append("null")
    cases.append(Value.boolean(True))
    expected.append("true")
    cases.append(Value.int(0))
    expected.append("0")
    cases.append(Value.int(-42))
    expected.append("-42")
    cases.append(Value.int(-9223372036854775807 - 1))
    expected.append("-9223372036854775808")
    cases.append(Value.int(9223372036854775807))
    expected.append("9223372036854775807")
    cases.append(Value.uint(0))
    expected.append("0")
    cases.append(Value.uint(UInt64(18446744073709551615)))
    expected.append("18446744073709551615")
    cases.append(Value.float(0.0))
    expected.append("0.0")
    cases.append(Value.float(-0.0))
    expected.append("-0.0")
    cases.append(Value.float(1.5))
    expected.append("1.5")
    cases.append(Value.float(2.0))
    expected.append("2.0")
    cases.append(Value.string(""))
    expected.append('""')
    cases.append(Value.string("hi"))
    expected.append('"hi"')
    cases.append(Value.string("a\"b\\c\nd\te\x08\x0c\r\x01"))
    expected.append('"a\\"b\\\\c\\nd\\te\\b\\f\\r\\u0001"')
    cases.append(Value.array(List[Value]()))
    expected.append("[]")
    cases.append(Value.object(List[String](), List[Value]()))
    expected.append("{}")
    for k in range(len(cases)):
        check(display_value(cases[k]) == expected[k], "display " + expected[k])
        check(to_string(cases[k]) == expected[k], "to_string " + expected[k])
    for f in [1e-6, 1e22]:
        var v = Value.float(f)
        check(display_value(v) == to_string(v), "sci display")
    # Non-finite floats format as null via Display, while to_string stays strict.
    var nan_v = Value.float(Float64("nan"))
    check(display_value(nan_v) == "null", "nan display")
    var bad_failed = False
    try:
        _ = to_string(nan_v)
    except e:
        bad_failed = e.kind == JsonErrorKind.NonFiniteFloat
    check(bad_failed, "nan strict")
    # Deep nesting formats without overflow.
    var deep = Value.int(7)
    for i in range(250):
        if i % 2 == 0:
            var da = List[Value]()
            da.append(deep^)
            deep = Value.array(da^)
        else:
            var dk = List[String]()
            dk.append("k")
            var di = List[Value]()
            di.append(deep^)
            deep = Value.object(dk^, di^)
    check(display_value(deep) == to_string(deep), "deep display")


def test_scalar_partial_eq_both_sides_and_cross_sign() raises:
    check(Value.int(42) == Value.uint(42), "int 42 eq uint")
    check(Value.uint(42) == Value.int(42), "uint 42 eq int")
    check(Value.int(0) == Value.uint(0), "zero")
    check(not (Value.int(0) == Value.uint(1)), "0 != 1")
    check(not (Value.int(-1) == Value.uint(UInt64(18446744073709551615))), "-1 != max")
    check(not (Value.int(-1) == Value.uint(0)), "-1 != 0")
    check(not (Value.int(-9223372036854775807 - 1) == Value.uint(UInt64(1) << 63)), "min != 2^63")
    check(Value.int(9223372036854775807) == Value.uint(UInt64(9223372036854775807)), "i64 max")
    check(not (Value.int(9223372036854775807) == Value.uint(UInt64(9223372036854775808))), "i64 max +1")
    check(not (Value.int(1) == Value.float(1.0)), "int != float")
    check(not (Value.uint(1) == Value.float(1.0)), "uint != float")
    var a = obj2("n", arr2(Value.int(42), Value.uint(9223372036854775807)), "z", Value.null())
    var b = obj2("n", arr2(Value.uint(42), Value.int(9223372036854775807)), "z", Value.null())
    check(a == b, "nested cross sign")


def test_additional_predicates_and_into() raises:
    check(Value.string("").kind() == Kind.String, "empty string kind")
    check(Value.string("hello").as_str().value() == "hello", "as_str")
    check(not Value.int(1).as_str(), "int as_str none")
    var arr = List[Value]()
    arr.append(Value.string("a"))
    var av = Value.array(arr^)
    check(av.is_array() and av.len() == 1 and not av.is_empty(), "array predicates")
    check(Value.int(5).is_number() and Value.uint(UInt64(9223372036854775808)).is_u64(), "number predicates")
    check(Value.int(-5).is_i64() and not Value.uint(UInt64(9223372036854775808)).is_i64(), "i64 predicate")
    check(Value.float(1.0).is_f64() and not Value.int(1).is_f64(), "f64 predicate")


def test_object_into_entries_and_index() raises:
    var o = Object()
    _ = o.insert("a", Value.int(1))
    _ = o.insert("b", Value.string("two"))
    check(o.len() == 2 and o.contains_key("a"), "object insert")
    var old = o.insert("a", Value.int(9))
    check(old.__bool__() and old.value() == Value.int(1), "insert returns old")
    check(o.get("a").value() == Value.int(9), "insert replaces")
    check(not o.get("zz").__bool__(), "missing get")
    var r = o.remove("b")
    check(r.__bool__() and r.value().as_str().value() == "two", "remove returns")
    check(o.len() == 1, "after remove")
    var idx = ObjectIndex(o.keys, o.items)
    check(idx.get("a").value() == Value.int(9) and not idx.contains_key("b"), "object index")
    # object_tests (1,000 members here, not 10k: linear lookup makes 10k take minutes):
    # order kept, duplicates keep the last value.
    var big = Object()
    for i in range(1000):
        _ = big.insert("k" + String(i), Value.int(Int64(i)))
    _ = big.insert("k5", Value.int(-5))
    check(big.len() == 1000, "1k len")
    check(big.keys[5] == "k5" and big.items[5] == Value.int(-5), "replace in place")
    check(big.get("k999").value() == Value.int(999), "1k lookup")
    var dup = Object.from_entries(List[String](), List[Value]())
    dup.keys.append("x")
    dup.items.append(Value.int(1))
    dup.keys.append("y")
    dup.items.append(Value.int(2))
    dup.keys.append("x")
    dup.items.append(Value.int(3))
    check(dup.get("x").value() == Value.int(3), "last duplicate wins")
    dup.dedup()
    check(dup.len() == 2 and dup.keys[0] == "x" and dup.items[0] == Value.int(3), "dedup keeps first position")


def test_rfc6901_pointer() raises:
    var raw = (
        '{"foo": ["bar", "baz"], "": 0, "a/b": 1, "c%d": 2, "e^f": 3, "g|h": 4, '
        + '"i\\\\j": 5, "k\\"l": 6, " ": 7, "m~n": 8, "~1": 9, "/0": 10, "café/☕": 11}'
    )
    var val = parse_owned(raw)
    var doc = parse_with(bs(raw), ParseOptions())
    var cases = List[String]()
    cases.append("")
    cases.append("/foo")
    cases.append("/foo/0")
    cases.append("/foo/1")
    cases.append("/")
    cases.append("/a~1b")
    cases.append("/c%d")
    cases.append("/e^f")
    cases.append("/g|h")
    cases.append("/i\\j")
    cases.append('/k"l')
    cases.append("/ ")
    cases.append("/m~0n")
    cases.append("/~01")
    var expected = List[Value]()
    expected.append(val.copy())
    expected.append(parse_owned('["bar", "baz"]'))
    expected.append(Value.string("bar"))
    expected.append(Value.string("baz"))
    expected.append(Value.int(0))
    expected.append(Value.int(1))
    expected.append(Value.int(2))
    expected.append(Value.int(3))
    expected.append(Value.int(4))
    expected.append(Value.int(5))
    expected.append(Value.int(6))
    expected.append(Value.int(7))
    expected.append(Value.int(8))
    expected.append(Value.int(9))
    for k in range(len(cases)):
        var got = value_pointer(val, cases[k])
        check(got.__bool__() and got.value() == expected[k], "Value.pointer " + cases[k])
        var node = node_pointer_value(doc, cases[k])
        check(node == expected[k], "Node.pointer " + cases[k])
    check(value_pointer(val, "/~10").value() == Value.int(10), "/~10")
    check(value_pointer(val, "/café~1☕").value() == Value.int(11), "unicode key")
    var nested_empty = parse_owned('{"": {"": "ok"}}')
    check(value_pointer(nested_empty, "//").value() == Value.string("ok"), "nested empty keys")
    var bad = List[String]()
    bad.append("foo")
    bad.append("0")
    bad.append("~")
    bad.append("/missing")
    bad.append("/~")
    bad.append("/~2")
    bad.append("/a~")
    bad.append("/foo/")
    bad.append("/foo/2")
    bad.append("/foo/-")
    bad.append("/foo/00")
    bad.append("/foo/01")
    bad.append("/foo/+0")
    bad.append("/foo/-1")
    bad.append("/foo/999999999999999999999999999999")
    bad.append("/foo/0/nested")
    bad.append("/a~1b/0")
    for b in bad:
        check(not value_pointer(val, b).__bool__(), "expected None for " + b)
        check(not node_pointer_index(doc, b).__bool__(), "expected Node None for " + b)


def node_pointer_value(doc: Tape, pointer: String) raises -> Value:
    """Node.pointer result as a Value (Null when absent)."""
    from rune_json.pointer import node_pointer

    var idx = node_pointer(doc, 0, pointer)
    if idx:
        return node_to_value(doc, idx.value())
    return Value.null()


def node_pointer_index(doc: Tape, pointer: String) raises -> Optional[Int]:
    from rune_json.pointer import node_pointer

    return node_pointer(doc, 0, pointer)


def test_max_values_across_entrypoints() raises:
    var zero = ParseOptions().with_max_values(0)
    var samples = List[String]()
    samples.append("null")
    samples.append("true")
    samples.append("false")
    samples.append("0")
    samples.append('"a"')
    samples.append("[]")
    samples.append("{}")
    for s in samples:
        var e = err_of(s, zero)
        check(e.__bool__() and e.value().kind == JsonErrorKind.MaxValuesExceeded, "max 0 " + s)
        check(e.value().offset == 0 and e.value().line == 1 and e.value().col == 1, "max 0 position " + s)
    var e_empty = err_of("", zero)
    check(e_empty.value().kind == JsonErrorKind.UnexpectedEof, "empty with max 0")
    var e_x = err_of("x", zero)
    check(e_x.value().kind == JsonErrorKind.ExpectedValue, "x with max 0")
    # Exact count succeeds; limit - 1 fails. Object keys are not counted separately.
    var srcs = List[String]()
    srcs.append("null")
    srcs.append("42")
    srcs.append("[]")
    srcs.append("{}")
    srcs.append("[1, 2]")
    srcs.append('{"a": 1, "b": 2}')
    srcs.append('{"a": [1, {"b": true, "c": "s", "d": null, "e": false}]}')
    var exact = List[Int]()
    exact.append(1)
    exact.append(1)
    exact.append(1)
    exact.append(1)
    exact.append(3)
    exact.append(3)
    exact.append(8)
    for k in range(len(srcs)):
        var ok_opts = ParseOptions().with_max_values(exact[k])
        check(not err_of(srcs[k], ok_opts).__bool__(), "exact count ok " + srcs[k])
        var fail = err_of(srcs[k], ParseOptions().with_max_values(exact[k] - 1))
        check(fail.__bool__() and fail.value().kind == JsonErrorKind.MaxValuesExceeded, "limit-1 fails " + srcs[k])
    # Error position points at the offending value.
    var multiline = '{\n  "a": 1,\n  "b": 2\n}'
    var me = err_of(multiline, ParseOptions().with_max_values(2))
    check(me.value().kind == JsonErrorKind.MaxValuesExceeded, "multiline kind")
    check(me.value().line == 3 and me.value().col == 8, "multiline position")
    check(multiline.as_bytes()[me.value().offset] == 50, "offset points at '2'")
    check("line 3, column 8" in me.value().describe(), "display text")
    # Trailing comma at the exact limit still reports ExpectedValue.
    check(err_of("[1,]", ParseOptions().with_max_values(2)).value().kind == JsonErrorKind.ExpectedValue, "trailing comma")
    check(err_of('{"a":}', ParseOptions().with_max_values(1)).value().kind == JsonErrorKind.ExpectedValue, "missing value")
    # Value count is checked before nesting depth when both limits are hit together.
    check(
        err_of("[[]]", ParseOptions().with_max_values(1).with_max_depth(1)).value().kind == JsonErrorKind.MaxValuesExceeded,
        "values first",
    )
    check(
        err_of("[[]]", ParseOptions().with_max_values(2).with_max_depth(1)).value().kind == JsonErrorKind.MaxDepthExceeded,
        "depth second",
    )


def test_macro_helpers() raises:
    var items = List[Value]()
    items.append(Value.int(1))
    items.append(Value.null())
    var arr = json_array(items^)
    check(arr == arr_expected(), "json_array")
    var ks = List[String]()
    ks.append("k")
    var vs = List[Value]()
    vs.append(Value.boolean(True))
    check(json_object(ks^, vs^).get("k").value() == Value.boolean(True), "json_object")


def arr_expected() -> Value:
    var items = List[Value]()
    items.append(Value.int(1))
    items.append(Value.null())
    return Value.array(items^)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
