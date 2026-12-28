# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/main.rs (inline tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Argument parsing and pixel validation for the rune-ref command line. The io sink test is not
# ported: the Mojo CLI writes whole strings instead of streaming through a JsonSink.

from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises

from rune_ref.generate import seeded
from rune_ref.main import Outputs


def test_hash_only_and_save_outputs_skip_provenance() raises:
    var cases = List[List[String]]()
    cases.append(List[String]())
    cases.append(["--seed", "7"])
    cases.append(["--scene", "in.json"])
    cases.append(["--scene", "in.json", "--save", "out.json"])
    cases.append(["--save", "--diff"])
    cases.append(["--scene", "--blame"])
    for args in cases:
        var outputs = Outputs.parse(args)
        assert_false(outputs.needs_provenance(False))
        assert_false(outputs.needs_provenance(True))

    var outputs = Outputs.parse(["--save", "--diff"])
    assert_equal(outputs.save.value(), "--diff")
    assert_false(outputs.diff)


def test_blame_and_gpu_diff_enable_provenance() raises:
    var blame = Outputs.parse(["--seed", "3", "--blame", "12,17"])
    assert_equal(blame.blame.value().x, 12)
    assert_equal(blame.blame.value().y, 17)
    assert_true(blame.needs_provenance(False))
    assert_true(blame.needs_provenance(True))

    var diff = Outputs.parse(["--scene", "in.json", "--diff"])
    assert_true(diff.diff)
    assert_false(diff.needs_provenance(False))
    assert_true(diff.needs_provenance(True))

    var both = Outputs.parse(["--blame", "0,0", "--diff"])
    assert_true(both.needs_provenance(False))
    assert_true(both.needs_provenance(True))

    var scoped = Outputs.parse(["--inspect-pixel", "4,5"])
    assert_equal(scoped.inspect_pixel.value().x, 4)
    assert_equal(scoped.inspect_pixel.value().y, 5)
    assert_false(scoped.needs_provenance(False))
    assert_false(scoped.needs_provenance(True))


def test_blame_validation_rejects_malformed_and_out_of_bounds_pixels() raises:
    with assert_raises():
        _ = Outputs.parse(["--blame", "12"])
    with assert_raises():
        _ = Outputs.parse(["--blame", "x,3"])

    var scene = seeded(0, 1)
    var oob = Outputs.parse(["--blame", "64,0"])
    with assert_raises():
        oob.validate_blame(scene)
    var ok = Outputs.parse(["--blame", "63,63"])
    ok.validate_blame(scene)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
