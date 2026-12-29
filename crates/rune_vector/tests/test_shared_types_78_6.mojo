# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/parse.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the 78.6 shared Bodymovin helpers (lottie/shared_types_78_6.mojo). No upstream test
covers these directly; the upstream lottie tests (budget_tests, tests, dotlottie_tests) need 78.7 onward."""

from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_json.value import Value
from rune_vector.lottie.shared_types_78_6 import (
    field_array,
    field_bool,
    field_f64,
    field_i64,
    field_obj,
    field_str,
    obj_get,
    obj_has,
    parse_hex_color,
    parse_vec2,
    srgb_array_to_color,
    val_f32,
)


def _obj2(k1: String, v1: Value, k2: String, v2: Value) -> Value:
    var keys = List[String]()
    keys.append(k1)
    keys.append(k2)
    var items = List[Value]()
    items.append(v1.copy())
    items.append(v2.copy())
    return Value.object(keys^, items^)


def test_obj_get_last_match_wins() raises:
    var o = _obj2("a", Value.int(1), "a", Value.int(2))
    var v = obj_get(o, "a")
    assert_true(Bool(v))
    assert_equal(v.value().as_i64().value(), Int64(2))
    assert_false(Bool(obj_get(o, "missing")))


def test_obj_has_checks_presence_even_for_null() raises:
    var o = _obj2("n", Value.null(), "s", Value.string("x"))
    assert_true(obj_has(o, "n"))
    assert_false(obj_has(o, "zz"))


def test_field_f64_and_f32_reject_non_numbers() raises:
    var o = _obj2("x", Value.float(1.5), "s", Value.string("nope"))
    assert_equal(field_f64(o, "x").value(), Float64(1.5))
    assert_false(Bool(field_f64(o, "s")))
    assert_equal(val_f32(Value.int(3)).value(), Float32(3.0))


def test_field_i64_accepts_int_and_truncates_float() raises:
    var o = _obj2("i", Value.int(-7), "f", Value.float(2.9))
    assert_equal(field_i64(o, "i").value(), Int64(-7))
    assert_equal(field_i64(o, "f").value(), Int64(2))
    assert_false(Bool(field_i64(o, "none")))


def test_field_bool_accepts_bool_and_nonzero_number() raises:
    var o = _obj2("t", Value.boolean(True), "one", Value.int(1))
    assert_true(field_bool(o, "t"))
    assert_true(field_bool(o, "one"))
    assert_false(field_bool(o, "absent"))


def test_field_str_array_obj() raises:
    var items = List[Value]()
    items.append(Value.int(1))
    var inner = _obj2("k", Value.int(4), "z", Value.null())
    var o = _obj2("s", Value.string("hi"), "arr", Value.array(items^))
    assert_equal(field_str(o, "s").value(), String("hi"))
    assert_equal(len(field_array(o, "arr").value()), 1)
    assert_false(Bool(field_array(o, "s")))
    var o2 = _obj2("o", inner.copy(), "n", Value.int(0))
    assert_true(Bool(field_obj(o2, "o")))
    assert_false(Bool(field_obj(o2, "n")))


def test_parse_vec2_reads_two_leading_numbers() raises:
    var items = List[Value]()
    items.append(Value.float(3.0))
    items.append(Value.int(4))
    items.append(Value.int(9))
    var v = parse_vec2(Value.array(items^))
    assert_true(Bool(v))
    assert_equal(v.value()[0], Float32(3.0))
    assert_equal(v.value()[1], Float32(4.0))
    var short = List[Value]()
    short.append(Value.int(1))
    assert_false(Bool(parse_vec2(Value.array(short^))))


def test_srgb_array_scales_legacy_0_255_export() raises:
    var arr = List[Value]()
    arr.append(Value.int(255))
    arr.append(Value.int(0))
    arr.append(Value.int(0))
    var c = srgb_array_to_color(arr).value()
    assert_equal(c.r, Float32(1.0))
    assert_equal(c.g, Float32(0.0))
    assert_equal(c.a, Float32(1.0))


def test_srgb_array_unit_range_keeps_alpha() raises:
    var arr = List[Value]()
    arr.append(Value.float(0.0))
    arr.append(Value.float(0.0))
    arr.append(Value.float(0.0))
    arr.append(Value.float(0.5))
    var c = srgb_array_to_color(arr).value()
    assert_equal(c.a, Float32(0.5))
    assert_equal(c.b, Float32(0.0))


def test_srgb_array_needs_three_channels() raises:
    var arr = List[Value]()
    arr.append(Value.float(0.5))
    arr.append(Value.float(0.5))
    assert_false(Bool(srgb_array_to_color(arr)))


def test_parse_hex_color_forms_and_trim() raises:
    var c3 = parse_hex_color(String(" #f00 ")).value()
    assert_equal(c3.r, Float32(1.0))
    assert_equal(c3.g, Float32(0.0))
    assert_equal(c3.a, Float32(1.0))
    var c8 = parse_hex_color(String("#00000080")).value()
    assert_true(c8.a > 0.49 and c8.a < 0.51)
    assert_false(Bool(parse_hex_color(String("ff0000"))))
    assert_false(Bool(parse_hex_color(String("#ff00"))))
    assert_false(Bool(parse_hex_color(String("#gg0000"))))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
