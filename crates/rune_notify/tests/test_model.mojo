# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Step 124.3 unit tests for the public functions of model.mojo (upstream has no inline
# tests for this module). Golden parity is checked by golden/model.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_notify.model import *


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()


def test_interruption_level_maps_urgency_codes() raises:
    assert_equal(un_interruption_level(URGENCY_LOW), 0)
    assert_equal(un_interruption_level(URGENCY_NORMAL), 1)
    assert_equal(un_interruption_level(URGENCY_TIME_SENSITIVE), 2)
    assert_equal(un_interruption_level(URGENCY_CRITICAL), 3)


def test_click_get_returns_first_match() raises:
    var info = List[Tuple[String, String]]()
    info.append(("k", "first"))
    info.append(("k", "second"))
    var click = Click("id1", info^)
    assert_equal(click.id, "id1")
    assert_equal(click.get("k").value(), "first")
    assert_false(click.get("missing").__bool__())


def test_click_action_and_input_accessors() raises:
    var info = List[Tuple[String, String]]()
    info.append((ACTION, "reply"))
    info.append((INPUT + "msg", "hello"))
    info.append((TOKEN, "tok"))
    var click = Click("n", info^)
    assert_equal(click.action().value(), "reply")
    assert_equal(click.input("msg").value(), "hello")
    assert_false(click.input("other").__bool__())
    assert_equal(click.activation_token().value(), "tok")


def test_click_on_notification_itself_has_no_action() raises:
    var click = Click("n", List[Tuple[String, String]]())
    assert_false(click.action().__bool__())
