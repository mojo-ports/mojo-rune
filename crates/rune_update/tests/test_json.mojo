# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/json/mod.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_update.json.mod import (
    Obj,
    TimingExtra,
    TimingMark,
    encode_timing_json_pretty,
    parse_value,
    to_string_value,
)


def test_duplicate_keys_resolve_last_wins_before_validation() raises:
    var obj = Obj(parse_value('{"a":"bad","a":42,"b":1,"b":null}'), "Sample")
    assert_equal(obj.req_u32("a"), 42)
    assert_false(Bool(obj.opt_u64("b")))
    assert_equal(obj.def_u32("missing", 0), 0)
    with assert_raises():
        _ = obj.def_u32("b", 0)

    var map = parse_value('{"k":"not-a-number","k":7,"m":9}')
    assert_equal(map.get("k").value().as_u64().value(), 7)
    assert_equal(map.get("m").value().as_u64().value(), 9)

    var single = Obj(parse_value('{"Only":"bad","Only":3}'), "Enum")
    var entry = single.single_entry()
    assert_equal(entry[0], "Only")
    assert_equal(entry[1].as_u64().value(), 3)

    var two = Obj(parse_value('{"A":1,"B":2}'), "Enum")
    with assert_raises():
        _ = two.single_entry()

    var val = parse_value('{"z":1,"a":{"x":"old","x":"new"},"arr":[{"k":1,"k":2}],"z":3}')
    assert_equal(to_string_value(val), '{"a":{"x":"new"},"arr":[{"k":2}],"z":3}')


def test_apply_timing_json_encodes_unified_schema_and_omitted_defaults() raises:
    var extra = TimingExtra()
    extra.click_epoch_us = Optional[UInt64](1_700_000_000_123_456)
    extra.verify_quick_us = Optional[UInt64](420)
    extra.full_hashes = Optional[UInt64](0)
    extra.full_dll_hashes = Optional[UInt64](0)
    extra.tx_mode = Optional[String](String("transacted"))
    extra.helper_age_us = Optional[UInt64](1_500)
    extra.exit_wait_us = Optional[UInt64](300)
    extra.identify_staged_us = Optional[UInt64](50)
    extra.identify_prior_us = Optional[UInt64](60)
    extra.place_us = Optional[UInt64](900)
    extra.spawn_us = Optional[UInt64](250)
    extra.ready_wait_us = Optional[UInt64](12_000)
    extra.ready_source = Optional[String](String("presented"))
    extra.apply_done_epoch_us = Optional[UInt64](1_700_000_000_140_000)
    extra.pre_wait_us = Optional[UInt64](330)
    extra.warm_us = Optional[UInt64](110)
    extra.lock_us = Optional[UInt64](220)
    var marks = List[TimingMark]()
    marks.append(TimingMark("helper.entered", 1_700_000_000_125_000, 0))
    var text = encode_timing_json_pretty(
        10, 9, String("2.0.0"), True, True, None,
        Optional[String](String("transacted")), Optional[String](String("ready_receipt")),
        1_700_000_000_125_000, marks, Optional[TimingExtra](extra.copy()),
    )
    var parsed = parse_value(text)
    assert_equal(parsed.get("pid").value().as_u64().value(), 10)
    assert_equal(parsed.get("wait_pid").value().as_u64().value(), 9)
    assert_equal(parsed.get("version").value().as_str().value(), "2.0.0")
    assert_true(parsed.get("error").value().is_null())
    assert_equal(parsed.get("launched_via").value().as_str().value(), "ready_receipt")
    assert_equal(parsed.get("click_epoch_us").value().as_u64().value(), 1_700_000_000_123_456)
    assert_equal(parsed.get("ready_source").value().as_str().value(), "presented")
    assert_equal(parsed.get("lock_us").value().as_u64().value(), 220)
    assert_equal(parsed.get("marks_delta_us").value().get("helper.entered").value().as_u64().value(), 0)

    var legacy = parse_value(encode_timing_json_pretty(
        1, 0, String("1.0.0"), False, False, Optional[String](String("boom")),
        None, None, 42, List[TimingMark](), None,
    ))
    assert_equal(legacy.get("error").value().as_str().value(), "boom")
    assert_false(Bool(legacy.get("click_epoch_us")))
    assert_false(Bool(legacy.get("pre_wait_us")))

    var defaults = parse_value(encode_timing_json_pretty(
        1, 0, String("1.0.0"), False, False, Optional[String](String("boom")),
        None, None, 42, List[TimingMark](), Optional[TimingExtra](TimingExtra()),
    ))
    assert_true(defaults.get("click_epoch_us").value().is_null())
    assert_true(defaults.get("ready_source").value().is_null())
    assert_false(Bool(defaults.get("warm_us")))

    var install = Obj(parse_value(
        '{"app":"demo","artifact":"win","channel":"dev","method":"direct","root":"C:\\\\demo"}'
    ), "InstallReceiptDoc")
    assert_false(Bool(install.opt_u64("click_epoch_us")))
    assert_false(Bool(install.opt_u64("verify_quick_us")))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
