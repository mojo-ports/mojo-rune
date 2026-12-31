# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/states.rs (behaviour checks; no upstream tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_false, assert_equal, assert_raises
from rune_el.states import StateAccess, StateRef


struct App(Copyable, Movable):
    var count: Int

    def __init__(out self, count: Int):
        self.count = count


struct Stage(Copyable, Movable):
    var label: Int

    def __init__(out self, label: Int):
        self.label = label


def test_one_slot_cast_hits_and_misses() raises:
    var app = App(7)
    var s = StateAccess(Pointer[App, MutAnyOrigin](to=app))
    var hit = s.cast[App]()
    assert_true(Bool(hit))
    assert_equal(hit.value()[].count, 7)
    hit.value()[].count = 9
    assert_equal(app.count, 9)
    assert_false(Bool(s.cast[Stage]()))


def test_downcast_raises_on_mismatch() raises:
    var app = App(1)
    var s = StateAccess(Pointer[App, MutAnyOrigin](to=app))
    assert_equal(s.downcast[App]()[].count, 1)
    with assert_raises(contains="different state type"):
        _ = s.downcast[Stage]()


def test_two_slots_app_first_then_extra() raises:
    var app = App(3)
    var stage = Stage(5)
    var s = StateAccess(Pointer[App, MutAnyOrigin](to=app), Pointer[Stage, MutAnyOrigin](to=stage))
    assert_equal(s.cast[App]().value()[].count, 3)
    assert_equal(s.cast[Stage]().value()[].label, 5)


def test_state_ref_mirrors_access() raises:
    var stage = Stage(11)
    var s = StateAccess(Pointer[Stage, MutAnyOrigin](to=stage))
    var r = s.as_state_ref()
    assert_equal(r.downcast[Stage]()[].label, 11)
    assert_false(Bool(r.cast[App]()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
