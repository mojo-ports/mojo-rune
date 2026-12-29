# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-wgsl/src/check/enable_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of check/enable_tests.rs at the `validate_enables` level.

Not ported: the parse-from-source half of both upstream tests (`parse_and_validate*` and the
`EMPTY_COMPUTE` source). It waits until the parser chain is ported. The `validate_enables` checks
below cover the same extension-name rules and capability rules.

Run: pixi run mojo run --Werror -I crates -I port crates/rune_wgsl/tests/test_check_enable.mojo
"""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_wgsl.check.enable import validate_enables
from rune_wgsl.lexer import WgslError
from rune_wgsl.lib import WgslCapabilities


def _one(ext: String) -> List[String]:
    var l = List[String]()
    l.append(ext)
    return l^


def _error_for(enables: List[String], caps: WgslCapabilities) raises -> WgslError:
    """Returns the error `validate_enables` raises, or fails the test if it does not raise."""
    try:
        _ = validate_enables(enables, caps)
    except e:
        return e^
    raise Error("validate_enables should have rejected the enables")


def test_rejects_unimplemented_subgroups_enable_directives() raises:
    for ext in ["subgroups", "subgroups_f16"]:
        var caps_list = List[WgslCapabilities]()
        caps_list.append(WgslCapabilities.empty())
        caps_list.append(WgslCapabilities.immediates() | WgslCapabilities.external_texture())
        caps_list.append(WgslCapabilities.all())
        for caps in caps_list:
            var err = _error_for(_one(ext), caps)
            assert_true(err.message.startswith("unsupported WGSL enable extension '" + ext + "'"))
            assert_true("not yet implemented" in err.message)
            assert_true(
                "create_shader_metallib" in err.message
                and "create_shader_spv" in err.message
                and "create_shader_dxbc" in err.message
                and "wgsl_hooks" in err.message
            )
            assert_false(err.has_span)

    var combined = List[String]()
    combined.append("f16")
    combined.append("subgroups")
    var combined_err = _error_for(combined, WgslCapabilities.all())
    assert_true(combined_err.message.startswith("unsupported WGSL enable extension 'subgroups'"))

    var unknown_err = _error_for(_one("nonexistent_ext"), WgslCapabilities.all())
    assert_equal(unknown_err.message, "unsupported WGSL enable extension 'nonexistent_ext'")


def test_accepts_supported_enable_directives() raises:
    for ext in ["f16", "clip_distances"]:
        _ = validate_enables(_one(ext), WgslCapabilities.empty())

    var dual_caps = WgslCapabilities.dual_source_blending()
    assert_true(validate_enables(_one("dual_source_blending"), dual_caps))

    var missing_cap = _error_for(_one("dual_source_blending"), WgslCapabilities.empty())
    assert_true("dual_source_blending" in missing_cap.message)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
