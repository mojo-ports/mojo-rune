# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports entry sorting, parse/write, scalar and container conversion cases from prefs_fast_tests.rs.
# Store mutation/reload is covered by test_prefs_store.mojo. Arbitrary custom Rust conversion-trait
# implementations remain explicit adapters because Mojo 1.3 cannot attach those traits to builtins.
# Also ports parse_map_str_and_maps_handle_large_shuffled_duplicates (PrefsEntries half only, as
# test_from_entries_large_shuffled_duplicates_match_last_write_reference; the BTreeMap/HashMap decode half is not ported).
from std.collections import Dict
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.prefs.value import (
    PrefsEntries,
    decode_bool,
    decode_f64,
    decode_optional_u32,
    decode_pair,
    decode_placement,
    decode_string_u8_map,
    decode_strings,
    decode_u8,
    encode_optional_u32,
    encode_pair,
    encode_placement,
    encode_string_u8_map,
    encode_strings,
    encode_f64,
    encode_i64,
    parse_map_bytes,
    parse_map_str,
    write_map_compact,
    write_map_pretty,
)
from rune_core.prefs.mod import Prefs, ERR_SERIALIZE
from rune_core.prefs.store import StringStore, key
from rune_json.value import Value


def _entries(keys: List[String], vals: List[Int64]) -> PrefsEntries:
    var vs = List[Value]()
    for v in vals:
        vs.append(encode_i64(v))
    return PrefsEntries.from_entries(keys, vs)


def test_from_entries_sorts_and_keeps_last_duplicate() raises:
    var keys = List[String]()
    keys.append("b")
    keys.append("a")
    keys.append("b")
    var vals = List[Int64]()
    vals.append(1)
    vals.append(2)
    vals.append(3)
    var e = _entries(keys, vals)
    assert_equal(len(e.keys), 2)
    assert_equal(e.keys[0], "a")
    assert_equal(e.keys[1], "b")
    assert_equal(e.get("b").value().as_i64().value(), 3)


def test_parse_map_str_preserves_last_duplicate_key_and_rejects_non_objects() raises:
    var parsed = parse_map_str(String("{\"x\":1,\"y\":2,\"x\":5}"))
    var e = parsed.take()
    assert_equal(len(e.keys), 2)
    assert_equal(e.get("x").value().as_i64().value(), 5)
    assert_true(not parse_map_str("[1,2]"))
    assert_true(not parse_map_str("not json"))


def test_insert_reuses_key_and_remove_keeps_order() raises:
    var e = PrefsEntries()
    e.insert("m", encode_i64(1))
    e.insert("a", encode_i64(2))
    e.insert("z", encode_i64(3))
    e.insert("m", encode_i64(4))
    assert_equal(e.keys[0], "a")
    assert_equal(e.keys[1], "m")
    assert_equal(e.keys[2], "z")
    assert_equal(e.get("m").value().as_i64().value(), 4)
    var removed = e.remove("m")
    assert_true(removed)
    assert_equal(len(e.keys), 2)
    assert_equal(e.keys[1], "z")
    e.clear()
    assert_true(e.is_empty())


def test_write_map_compact_matches_expected_bytes() raises:
    var e = PrefsEntries()
    e.insert("b", Value.string("x"))
    e.insert("a", encode_i64(1))
    assert_equal(write_map_compact(e), '{"a":1,"b":"x"}')
    assert_equal(write_map_compact(PrefsEntries()), "{}")


def test_write_map_pretty_round_trips_through_parse() raises:
    var e = PrefsEntries()
    e.insert("a", encode_i64(1))
    e.insert("b", Value.boolean(True))
    var text = write_map_pretty(e)
    var parsed_back = parse_map_str(text)
    var back = parsed_back.take()
    assert_true(back.get("b").value().as_bool().value())
    assert_equal(back.get("a").value().as_i64().value(), 1)


def test_decoders_reject_wrong_shape_and_range() raises:
    assert_true(not decode_u8(encode_i64(256)))
    assert_true(not decode_u8(encode_i64(-1)))
    assert_equal(decode_u8(encode_i64(255)).value(), 255)
    assert_true(not decode_bool(encode_i64(1)))
    assert_true(encode_f64(Float64(1.5)) == encode_f64(Float64(1.5)))
    assert_equal(decode_f64(encode_f64(Float64(2.5))).value(), 2.5)
    var nan_rejected = False
    try:
        _ = encode_f64(Float64(0) / Float64(0))
    except:
        nan_rejected = True
    assert_true(nan_rejected)


def test_string_lists_nested_tuples_and_placement_round_trip() raises:
    var folds: List[String] = ["Sidebar", "Buttons"]
    var folds_value = encode_strings(folds)
    var decoded_folds_opt = decode_strings(folds_value)
    var decoded_folds = decoded_folds_opt.take()
    assert_equal(len(decoded_folds), 2)
    assert_equal(decoded_folds[0], "Sidebar")
    assert_equal(decoded_folds[1], "Buttons")
    assert_true(not decode_strings(encode_i64(1)))

    var nested = encode_pair(
        Value.string("outer"),
        encode_pair(Value.int(7), Value.string("inner")),
    )
    var outer_opt = decode_pair(nested)
    var outer = outer_opt.take()
    assert_equal(outer[0].as_str().value(), "outer")
    var inner_opt = decode_pair(outer[1])
    var inner = inner_opt.take()
    assert_equal(inner[0].as_i64().value(), 7)
    assert_equal(inner[1].as_str().value(), "inner")

    var placement: Tuple[
        Tuple[Int32, Int32],
        Tuple[UInt32, UInt32],
        Float64,
        Bool,
        Bool,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
    ] = (
        (Int32(-12), Int32(48)),
        (UInt32(1280), UInt32(720)),
        Float64(2.0),
        False,
        True,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]](
            ((Int32(0), Int32(0)), (UInt32(800), UInt32(600)))
        ),
    )
    var round_trip = decode_placement(encode_placement(placement)).value()
    assert_equal(round_trip[0][0], -12)
    assert_equal(round_trip[0][1], 48)
    assert_equal(round_trip[1][0], 1280)
    assert_equal(round_trip[1][1], 720)
    assert_equal(round_trip[2], 2.0)
    assert_false(round_trip[3])
    assert_true(round_trip[4])
    assert_equal(round_trip[5].value()[1][1], 600)
    var prefs = Prefs.memory()
    assert_false(prefs.set_placement("placement", placement))
    var pref_placement = prefs.get_placement("placement").value()
    assert_equal(pref_placement[0][0], -12)
    assert_equal(pref_placement[1][1], 720)
    assert_equal(pref_placement[5].value()[1][0], 800)


def test_string_u8_maps_keep_last_duplicate_and_reject_invalid_last_value() raises:
    var parsed_opt = parse_map_str('{"a":"old","a":2,"b":9}')
    var parsed = parsed_opt.take()
    var source = Value.object(parsed.keys.copy(), parsed.vals.copy())
    var decoded_opt = decode_string_u8_map(source)
    var decoded = decoded_opt.take()
    assert_equal(decoded.get("a").value(), 2)
    assert_equal(decoded.get("b").value(), 9)

    var invalid_opt = parse_map_str('{"a":2,"a":"bad","b":9}')
    var invalid = invalid_opt.take()
    var invalid_source = Value.object(invalid.keys.copy(), invalid.vals.copy())
    assert_true(not decode_string_u8_map(invalid_source))
    assert_true(not decode_string_u8_map(encode_i64(3)))

    var labels = Dict[String, UInt8]()
    labels["b"] = UInt8(2)
    labels["a"] = UInt8(1)
    var encoded = encode_string_u8_map(labels)
    var round_trip_opt = decode_string_u8_map(encoded)
    var round_trip = round_trip_opt.take()
    assert_equal(round_trip.get("a").value(), 1)
    assert_equal(round_trip.get("b").value(), 2)


def test_option_u32_and_pref_api_round_trip() raises:
    var absent = encode_optional_u32(None)
    var absent_decoded = decode_optional_u32(absent)
    assert_true(absent_decoded[0])
    assert_true(not absent_decoded[1])
    var present = decode_optional_u32(encode_optional_u32(Optional[UInt32](4000000000)))
    assert_true(present[0])
    assert_equal(present[1].value(), 4000000000)
    var bad = decode_optional_u32(Value.string("wrong"))
    assert_false(bad[0])

    var prefs = Prefs.memory()
    assert_false(prefs.set_strings("folds", ["Sidebar", "Buttons"]))
    assert_equal(prefs.get_strings("folds").value()[1], "Buttons")
    assert_false(prefs.set_u8_map("labels", Dict[String, UInt8]()))
    var labels = Dict[String, UInt8]()
    labels["a"] = UInt8(1)
    labels["b"] = UInt8(2)
    assert_false(prefs.set_u8_map("labels", labels))
    assert_equal(prefs.get_u8_map("labels").value().get("b").value(), 2)
    assert_false(prefs.set_optional_u32("none_opt", None))
    var optional = prefs.get_optional_u32("none_opt")
    assert_true(optional[0])
    assert_true(not optional[1])
    assert_true(not prefs.get_optional_u32("missing")[0])

    var arbitrary = List[Value]()
    arbitrary.append(Value.string("x"))
    arbitrary.append(Value.int(2))
    assert_false(prefs.set_array("array", arbitrary))
    var array_opt = prefs.get_array("array")
    var array = array_opt.take()
    assert_equal(array[0].as_str().value(), "x")
    assert_equal(array[1].as_i64().value(), 2)

    var object = PrefsEntries()
    object.insert("enabled", Value.boolean(True))
    object.insert("count", Value.int(4))
    assert_false(prefs.set_object("object", object))
    var object_opt = prefs.get_object("object")
    var object_back = object_opt.take()
    assert_true(object_back.get("enabled").value().as_bool().value())
    assert_equal(object_back.get("count").value().as_i64().value(), 4)

    assert_false(prefs.set_pair("pair", Value.string("left"), Value.int(9)))
    var pair_opt = prefs.get_pair("pair")
    var pair = pair_opt.take()
    assert_equal(pair[0].as_str().value(), "left")
    assert_equal(pair[1].as_i64().value(), 9)

    assert_false(prefs.set_optional_value("optional_value", None))
    assert_true(prefs.contains("optional_value"))
    var stored_null = prefs.get_optional_value("optional_value")
    assert_true(stored_null[0])
    assert_true(not stored_null[1])
    var missing_optional = prefs.get_optional_value("missing_optional")
    assert_false(missing_optional[0])
    assert_true(not missing_optional[1])

    var nan = Float64(0.0) / Float64(0.0)
    var nested_values = List[Value]()
    nested_values.append(Value.float(nan))
    var nested_non_finite = Value.array(nested_values^)
    var raw_error = prefs.set_value("nested_non_finite", nested_non_finite^)
    assert_true(raw_error)
    assert_equal(raw_error.value().kind, ERR_SERIALIZE)
    assert_false(prefs.contains("nested_non_finite"))

    var bad_array = List[Value]()
    bad_array.append(Value.float(nan))
    var array_error = prefs.set_array("array_non_finite", bad_array)
    assert_true(array_error)
    assert_equal(array_error.value().kind, ERR_SERIALIZE)
    var bad_object = PrefsEntries()
    bad_object.insert("x", Value.float(nan))
    var object_error = prefs.set_object("object_non_finite", bad_object)
    assert_true(object_error)
    assert_equal(object_error.value().kind, ERR_SERIALIZE)
    var pair_error = prefs.set_pair("pair_non_finite", Value.string("x"), Value.float(nan))
    assert_true(pair_error)
    assert_equal(pair_error.value().kind, ERR_SERIALIZE)

    var bad_placement: Tuple[
        Tuple[Int32, Int32],
        Tuple[UInt32, UInt32],
        Float64,
        Bool,
        Bool,
        Optional[Tuple[Tuple[Int32, Int32], Tuple[UInt32, UInt32]]],
    ] = (
        (Int32(0), Int32(0)),
        (UInt32(10), UInt32(20)),
        Float64(0.0) / Float64(0.0),
        False,
        True,
        None,
    )
    var placement_error = prefs.set_placement("bad_placement", bad_placement)
    assert_true(placement_error)
    assert_equal(placement_error.value().kind, ERR_SERIALIZE)
    assert_false(prefs.contains("bad_placement"))


def test_from_entries_large_shuffled_duplicates_match_last_write_reference() raises:
    var keys = List[String]()
    var vals = List[Value]()
    var expected = Dict[String, Int64]()
    for step in range(36):
        var idx = (step * 7 + 3) % 12
        var key = "key_" + ("0" if idx < 10 else "") + String(idx)
        keys.append(key)
        if step < 24 and step % 3 == 0:
            vals.append(Value.string("superseded"))
            _ = expected.pop(key, Int64(0))
        else:
            var v = Int64(step + 100)
            vals.append(encode_i64(v))
            expected[key] = v
    assert_equal(len(expected), 12)
    var e = PrefsEntries.from_entries(keys, vals)
    assert_equal(len(e.keys), 12)
    for i in range(len(e.keys) - 1):
        assert_true(e.keys[i] < e.keys[i + 1])
    for k in e.keys:
        assert_equal(e.get(k).value().as_i64().value(), expected[k])


def test_write_map_pretty_and_parse_map_bytes_match_reference() raises:
    var empty_parsed = parse_map_str(String("{}"))
    var empty = empty_parsed.take()
    assert_equal(write_map_pretty(empty), "{}")
    var parsed_opt = parse_map_str(String('{"z":2,"a":1,"m":[true,false,null],"a":9}'))
    var parsed = parsed_opt.take()
    assert_equal(len(parsed.keys), 3)
    assert_equal(parsed.keys[0], "a")
    assert_equal(parsed.keys[1], "m")
    assert_equal(parsed.keys[2], "z")
    assert_equal(parsed.get("a").value().as_i64().value(), 9)
    var pretty = write_map_pretty(parsed)
    var back_opt = parse_map_str(pretty)
    var back = back_opt.take()
    assert_equal(len(back.keys), 3)
    assert_equal(back.get("z").value().as_i64().value(), 2)
    assert_equal(back.get("a").value().as_i64().value(), 9)
    var bad = List[UInt8]()
    bad.append(UInt8(255))
    bad.append(UInt8(254))
    assert_true(not parse_map_bytes(bad))
    assert_true(not parse_map_str("[1,2]"))


def test_store_keys_follow_the_sanitized_app_id() raises:
    assert_equal(key("com.example.notes"), "rune.prefs.com.example.notes")
    assert_equal(key(""), "rune.prefs.app")


def test_store_set_remove_clear_and_reload_equality_parity() raises:
    var store = StringStore()
    var storage_key = key("fast-parity")
    store.set(storage_key, '{"z":1,"a":"old","m":2,"a":10}')
    var prefs = Prefs.in_store("fast-parity", store^)
    assert_equal(prefs.get_i64("a").value(), 10)
    assert_equal(prefs.get_i64("m").value(), 2)
    assert_equal(prefs.get_i64("z").value(), 1)
    assert_false(prefs.reload())

    # Same content in a different key order is not a change.
    var external = prefs.store_snapshot()
    external.set(storage_key, '{"a":10,"m":2,"z":1}')
    assert_false(prefs.reload_from_store(external^))

    var external2 = prefs.store_snapshot()
    external2.set(storage_key, '{"a":10,"m":3,"sibling":true,"z":1}')
    assert_true(prefs.reload_from_store(external2^))
    assert_equal(prefs.get_i64("m").value(), 3)
    assert_true(prefs.get_bool("sibling").value())

    _ = prefs.set_i64("a", 11)
    assert_equal(prefs.get_i64("a").value(), 11)
    var after_set = prefs.store_snapshot()
    assert_equal(after_set.get(storage_key).value(), '{"a":11,"m":3,"sibling":true,"z":1}')

    _ = prefs.remove("m")
    assert_false(prefs.contains("m"))
    var after_remove = prefs.store_snapshot()
    assert_equal(after_remove.get(storage_key).value(), '{"a":11,"sibling":true,"z":1}')

    _ = prefs.clear()
    assert_false(prefs.contains("a"))
    var after_clear = prefs.store_snapshot()
    assert_equal(after_clear.get(storage_key).value(), "{}")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
