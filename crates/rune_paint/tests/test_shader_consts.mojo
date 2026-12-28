# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/shader_consts_tests.rs
# (checked_in_shader_consts_match_wgsl) and the Rust-side drift guard.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The parse of the local `shaders/*.wgsl` must equal the checked-in constants text, byte for byte.

The expected text is `golden/shader_consts/rust_shader_consts.rs`, a copy of upstream's
`src/shader_consts.rs`. Run from the project root.
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_paint.shader_consts_check import load_shader_sources, parse_shader_consts


def _checked_in() raises -> String:
    return open("crates/rune_paint/golden/shader_consts/rust_shader_consts.rs", "r").read().replace("\r\n", "\n")


def _parse_local(clip_override: String = "") raises -> String:
    var src = load_shader_sources("crates/rune_paint/shaders")
    var clip = src[0]
    if clip_override != "":
        clip = clip.replace("1.52866483", clip_override)
    return parse_shader_consts("shaders", clip, src[1], src[2], src[3], src[4], src[5])


def test_checked_in_consts_match_wgsl() raises:
    assert_equal(_parse_local(), _checked_in())


def test_drifted_clip_constant_is_detected() raises:
    # A one-digit change to CONTINUOUS_K must change the generated text (drift guard).
    var drifted = _parse_local("1.52866484")
    assert_false(drifted == _checked_in())
    assert_true("pub const CONTINUOUS_K: f32 = 1.52866484_f32;" in drifted)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
