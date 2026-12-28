# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src (shared items of part 106.1)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Checks the constants ported so far against their Rust values. DEFERRED: the Rust printer golden diff
# (golden/shared_types_106_1/) and the other shared items of 106.1, see the header of shared_types_106_1.mojo.
from std.testing import assert_equal, TestSuite

from rune_render_core.shared_types_106_1 import (
    COMPACT_GLYPH_BYTES,
    COMPACT_MAX_STYLES,
    COMPACT_STYLE_BLOCK_BYTES,
    COMPACT_STYLE_ENTRY_BYTES,
    MAX_SHADER_PIPELINES,
)


def test_compact_constants() raises:
    assert_equal(COMPACT_MAX_STYLES, 64)
    assert_equal(Int(COMPACT_GLYPH_BYTES), 24)
    assert_equal(Int(COMPACT_STYLE_ENTRY_BYTES), 64)
    assert_equal(Int(COMPACT_STYLE_BLOCK_BYTES), 4096)


def test_shader_pipeline_cap() raises:
    assert_equal(MAX_SHADER_PIPELINES, 64)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
