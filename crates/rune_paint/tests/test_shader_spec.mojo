# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/shader_spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ShaderSpec identity: equal source and entry share a hash and compare equal; any change does not.

The hash values are a documented deviation (FNV-1a, not BLAKE3); only these properties are tested.
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_paint.shader_spec import ShaderSpec


def test_same_source_and_entry_share_hash() raises:
    var a = ShaderSpec.new("fn fs() {}")
    var b = ShaderSpec.new("fn fs() {}")
    assert_equal(a.content_hash(), b.content_hash())
    assert_true(a == b)


def test_default_entry_is_fs_main() raises:
    var a = ShaderSpec.new("src")
    var b = ShaderSpec.with_entry_point("src", "fs_main")
    assert_equal(a.entry_point(), "fs_main")
    assert_true(a == b)


def test_entry_point_and_source_change_identity() raises:
    var base = ShaderSpec.new("src")
    assert_false(base == ShaderSpec.with_entry_point("src", "other"))
    assert_false(base == ShaderSpec.new("src "))
    assert_false(base.content_hash() == ShaderSpec.with_entry_point("src", "other").content_hash())


def test_entry_and_source_do_not_run_together() raises:
    # Domain separators keep ("ab", "c") and ("a", "bc") from hashing the same byte stream.
    var a = ShaderSpec.with_entry_point("c", "ab")
    var b = ShaderSpec.with_entry_point("bc", "a")
    assert_false(a == b)
    assert_false(a.content_hash() == b.content_hash())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
