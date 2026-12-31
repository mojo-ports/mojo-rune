# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/protocol.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.3 unit tests for the public functions of protocol.mojo (upstream has no inline
# tests for this module). Golden parity is checked by golden/protocol.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_notify.protocol import *


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_valid_scheme_needs_two_rfc3986_chars() raises:
    assert_true(is_valid_scheme("rune"))
    assert_true(is_valid_scheme("a+b-c.d"))
    assert_false(is_valid_scheme("r"))
    assert_false(is_valid_scheme(""))
    assert_false(is_valid_scheme("1rune"))
    assert_false(is_valid_scheme("ru ne"))


def test_decode_args_percent_decodes_and_sorts_pairs() raises:
    var pairs = decode_args("b=2&a=1%20x&flag")
    assert_equal(len(pairs), 3)
    assert_equal(pairs[0][0], "a")
    assert_equal(pairs[0][1], "1 x")
    assert_equal(pairs[1][0], "b")
    assert_equal(pairs[1][1], "2")
    assert_equal(pairs[2][0], "flag")
    assert_equal(pairs[2][1], "")


def test_decode_args_empty_is_empty() raises:
    assert_equal(len(decode_args("")), 0)


def test_parse_click_reads_id_and_info() raises:
    var click = parse_protocol_click("rune://notification/abc?rune.action=open", "rune")
    assert_true(click.__bool__())
    var c = click.value().copy()
    assert_equal(c.id, "abc")
    assert_equal(c.action().value(), "open")
    assert_equal(c.get("rune.action").value(), "open")


def test_parse_click_matches_scheme_and_host_case_insensitively() raises:
    var click = parse_protocol_click("RUNE://Notification/abc/", "rune")
    assert_true(click.__bool__())
    assert_equal(click.value().copy().id, "abc")


def test_parse_click_rejects_malformed_urls() raises:
    assert_false(parse_protocol_click("other://notification/abc", "rune").__bool__())
    assert_false(parse_protocol_click("rune:/notification/abc", "rune").__bool__())
    assert_false(parse_protocol_click("rune://other/abc", "rune").__bool__())
    assert_false(parse_protocol_click("rune://notification/", "rune").__bool__())
    assert_false(parse_protocol_click("rune://notification/abc#frag", "rune").__bool__())
    assert_false(parse_protocol_click("rune://notification/..", "rune").__bool__())
    assert_false(parse_protocol_click("rune://notification/a%2Fb", "rune").__bool__())
