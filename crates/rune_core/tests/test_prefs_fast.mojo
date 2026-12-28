# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the entry-list, parse and write tests of prefs_fast_tests.rs that need no store backend.
# Not ported here: store_set_remove_clear_and_reload_equality_parity (needs the store backend, 57.12),
# from_prefs_value_maps_cover_sorted_fast_path_and_errors (Option/Vec/Map conversions are not ported),
# parse_map_str_and_maps_handle_large_shuffled_duplicates (uses a BTreeMap reference).
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.prefs.value import (
    PrefsEntries,
    decode_bool,
    decode_f64,
    decode_u8,
    encode_f64,
    encode_i64,
    parse_map_str,
    write_map_compact,
    write_map_pretty,
)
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
