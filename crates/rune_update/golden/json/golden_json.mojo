# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/json/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same cases as the Rust scratch crate golden/json/rust (diff against expected.txt)."""
from rune_update.json.mod import (
    TimingExtra,
    TimingMark,
    encode_timing_json_pretty,
    parse_value,
    to_string_value,
)


def marks() -> List[TimingMark]:
    var m = List[TimingMark]()
    m.append(TimingMark("helper.entered", 1_700_000_000_125_000, 0))
    m.append(TimingMark("apply.done", 1_700_000_000_140_000, 15_000))
    m.append(TimingMark("a.x", 5, 1))
    m.append(TimingMark("apply.done", 1_700_000_000_141_000, 16_000))
    return m^


def main() raises:
    print("CASE legacy")
    print(encode_timing_json_pretty(1, 0, String("1.0.0"), False, False, Optional[String](String("boom")), None, None, 42, List[TimingMark](), None))
    print("CASE default_extra")
    print(encode_timing_json_pretty(1, 0, String("1.0.0"), False, False, Optional[String](String("boom")), None, None, 42, List[TimingMark](), Optional[TimingExtra](TimingExtra())))
    var full = TimingExtra()
    full.click_epoch_us = Optional[UInt64](1_700_000_000_123_456)
    full.verify_quick_us = Optional[UInt64](420)
    full.full_hashes = Optional[UInt64](0)
    full.full_dll_hashes = Optional[UInt64](0)
    full.tx_mode = Optional[String](String("transacted"))
    full.helper_age_us = Optional[UInt64](1_500)
    full.exit_wait_us = Optional[UInt64](300)
    full.identify_staged_us = Optional[UInt64](50)
    full.identify_prior_us = Optional[UInt64](60)
    full.place_us = Optional[UInt64](900)
    full.spawn_us = Optional[UInt64](250)
    full.ready_wait_us = Optional[UInt64](12_000)
    full.ready_source = Optional[String](String("presented"))
    full.apply_done_epoch_us = Optional[UInt64](1_700_000_000_140_000)
    full.pre_wait_us = Optional[UInt64](330)
    full.warm_us = Optional[UInt64](110)
    full.lock_us = Optional[UInt64](220)
    print("CASE full")
    print(encode_timing_json_pretty(10, 9, String("2.0.0"), True, True, None, Optional[String](String("transacted")), Optional[String](String("ready_receipt")), 1_700_000_000_125_000, marks(), Optional[TimingExtra](full.copy())))
    var partial = TimingExtra()
    partial.pre_wait_us = Optional[UInt64](7)
    partial.tx_mode = Optional[String](String('x"y'))
    var two = List[TimingMark]()
    two.append(TimingMark("helper.entered", 1_700_000_000_125_000, 0))
    two.append(TimingMark("apply.done", 1_700_000_000_140_000, 15_000))
    print("CASE partial")
    print(encode_timing_json_pretty(3, 2, String("v"), False, True, None, None, None, 9, two, Optional[TimingExtra](partial.copy())))
    print("CASE dedup")
    print(to_string_value(parse_value('{"z":1,"a":{"x":"old","x":"new"},"arr":[{"k":1,"k":2}],"z":3}')))
