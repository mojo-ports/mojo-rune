# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no test for AppSpec::new; this checks its defaults and Env's.
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune.flat_core.app_spec import AppSpec
from rune.flat_core.el import Cx, El, el
from rune_el.runtime.cx.env import Env


struct St(Movable):
    var n: Int

    def __init__(out self):
        self.n = 3


def make() -> St:
    return St()


def view(s: St, mut cx: Cx[St]) -> El[St]:
    return el[St]()


def test_app_spec_new_defaults() raises:
    var spec = AppSpec[St]("Title", (Float32(800.0), Float32(600.0)), make, view)
    assert_equal(spec.title, "Title")
    assert_equal(spec.size[0], 800.0)
    assert_false(Bool(spec.min_size))
    assert_equal(len(spec.scenes), 0)
    assert_equal(len(spec.fonts), 0)
    assert_equal(spec.families[0], "Inter")
    assert_equal(spec.families[1], "ui-monospace")
    assert_false(Bool(spec.setup))
    assert_false(Bool(spec.poll))
    assert_false(Bool(spec.on_key))
    assert_equal((spec.init)().n, 3)


def test_env_default_is_dark_scale_one() raises:
    var e = Env.default()
    assert_true(e.system_dark)
    assert_equal(e.scale, 1.0)
    assert_true(Env(False, 2.0) != e)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
