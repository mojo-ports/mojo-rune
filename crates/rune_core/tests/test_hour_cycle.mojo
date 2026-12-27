# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/hour_cycle_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.hour_cycle import *


def is_h24(o: Optional[HourCycle]) -> Bool:
    return Bool(o) and o.value() == HourCycle.H24


def is_h12(o: Optional[HourCycle]) -> Bool:
    return Bool(o) and o.value() == HourCycle.H12


def is_none(o: Optional[HourCycle]) -> Bool:
    return not Bool(o)


def test_helpers_and_default() raises:
    assert_true(HourCycle.H24.is_24_hour())
    assert_true(not HourCycle.H24.is_12_hour())
    assert_true(HourCycle.H12.is_12_hour())
    assert_true(not HourCycle.H12.is_24_hour())
    assert_true(HourCycle.from_is_24_hour(True) == HourCycle.H24)
    assert_true(HourCycle.from_is_24_hour(False) == HourCycle.H12)


def test_windows_time_format() raises:
    assert_true(is_h24(from_windows_time_format("HH:mm")))
    assert_true(is_h24(from_windows_time_format("H:mm:ss")))
    assert_true(is_h24(from_windows_time_format("HH'h'mm'm'")))
    assert_true(is_h12(from_windows_time_format("h:mm a")))
    assert_true(is_h12(from_windows_time_format("h:mm:ss tt")))
    assert_true(is_h12(from_windows_time_format("hh:mm tt")))
    assert_true(is_h12(from_windows_time_format("'H' h:mm")))
    assert_true(is_h12(from_windows_time_format("'Hour' h:mm tt")))
    assert_true(is_h12(from_windows_time_format("'' 'H' h:mm")))
    assert_true(is_h12(from_windows_time_format("'It''s H' h:mm")))
    assert_true(is_h24(from_windows_time_format("'h' HH:mm")))
    assert_true(is_none(from_windows_time_format("mm:ss")))
    assert_true(is_none(from_windows_time_format("")))


def test_apple_format_template() raises:
    assert_true(is_h24(from_apple_format_template("HH")))
    assert_true(is_h24(from_apple_format_template("H")))
    assert_true(is_h24(from_apple_format_template("k")))
    assert_true(is_h24(from_apple_format_template("HH 'ч.'")))
    assert_true(is_h12(from_apple_format_template("h a")))
    assert_true(is_h12(from_apple_format_template("K a")))
    assert_true(is_h12(from_apple_format_template("'H' h a")))
    assert_true(is_h12(from_apple_format_template("'k' K a")))
    assert_true(is_h24(from_apple_format_template("'h' k")))
    assert_true(is_none(from_apple_format_template("")))


def test_intl_hour_cycle() raises:
    assert_true(is_h24(from_intl_hour_cycle("h23")))
    assert_true(is_h24(from_intl_hour_cycle("h24")))
    assert_true(is_h24(from_intl_hour_cycle(" H23 ")))
    assert_true(is_h12(from_intl_hour_cycle("h11")))
    assert_true(is_h12(from_intl_hour_cycle("h12")))
    assert_true(is_h12(from_intl_hour_cycle("H12")))
    assert_true(is_none(from_intl_hour_cycle("")))
    assert_true(is_none(from_intl_hour_cycle("24h")))
    assert_true(from_intl_hour12(True) == HourCycle.H12)
    assert_true(from_intl_hour12(False) == HourCycle.H24)


def test_gnome_clock_format() raises:
    assert_true(is_h24(from_gnome_clock_format("24h")))
    assert_true(is_h12(from_gnome_clock_format("12h")))
    assert_true(is_h24(from_gnome_clock_format(" 24H ")))
    assert_true(is_h12(from_gnome_clock_format(" 12H ")))
    assert_true(is_none(from_gnome_clock_format("")))
    assert_true(is_none(from_gnome_clock_format("h23")))


def env_a(name: String) -> Optional[String]:
    if name == "LC_ALL":
        return Optional[String]("de_DE.UTF-8")
    if name == "LC_TIME" or name == "LANG":
        return Optional[String]("en_US.UTF-8")
    return None


def env_b(name: String) -> Optional[String]:
    if name == "LC_TIME":
        return Optional[String]("en_US.UTF-8")
    if name == "LANG":
        return Optional[String]("de_DE.UTF-8")
    return None


def env_c(name: String) -> Optional[String]:
    if name == "LC_TIME":
        return Optional[String]("C.UTF-8")
    if name == "LANG":
        return Optional[String]("en_US.UTF-8")
    return None


def test_posix_and_locale_tags() raises:
    assert_true(is_h12(from_locale_tag("en_US.UTF-8")))
    assert_true(is_h12(from_locale_tag("en-AU")))
    assert_true(is_h12(from_locale_tag("en-CA")))
    assert_true(is_h24(from_locale_tag("fr-CA")))
    assert_true(is_h24(from_locale_tag("en_GB.UTF-8")))
    assert_true(is_h24(from_locale_tag("de_DE.UTF-8@euro")))
    assert_true(is_h24(from_locale_tag("ja-JP")))
    assert_true(is_h24(from_locale_tag("en-US-u-hc-h23")))
    assert_true(is_h12(from_locale_tag("de-DE-u-hc-h12")))
    assert_true(is_none(from_locale_tag("C")))
    assert_true(is_none(from_locale_tag("C.UTF-8")))
    assert_true(is_none(from_locale_tag("POSIX")))
    assert_true(is_none(from_locale_tag("")))
    assert_true(is_h24(from_posix_env(env_a)))
    assert_true(is_h12(from_posix_env(env_b)))
    assert_true(is_none(from_posix_env(env_c)))


def test_android_store() raises:
    var s = AndroidHourCycleStore()
    s.clear_android_hour_cycle()
    assert_true(is_none(s.android_hour_cycle()))
    assert_true(s.set_android_is_24_hour(False) == HourCycle.H12)
    assert_true(is_h12(s.android_hour_cycle()))
    assert_true(s.set_android_is_24_hour(True) == HourCycle.H24)
    assert_true(is_h24(s.android_hour_cycle()))
    assert_true(s.set_android_hour_cycle(HourCycle.H12) == HourCycle.H12)
    assert_true(is_h12(s.android_hour_cycle()))
    s.clear_android_hour_cycle()
    assert_true(is_none(s.android_hour_cycle()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
