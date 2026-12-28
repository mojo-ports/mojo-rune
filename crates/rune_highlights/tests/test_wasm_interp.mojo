# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-highlights/src/wasmi_host_tests.rs (module shape checks)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks the wasm parser and interpreter: the module's shape, the entry point, and one Rust highlight."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_highlights.lib import Highlighter, lang_from_name
from rune_highlights.wasm_interp import wasm_new
from rune_highlights.wasm_module import parse_module
from rune_highlights.wasm_bytes import WASM_HEX, WASM_LEN


def _hexval(c: UInt8) -> Int:
    if c >= 97:
        return Int(c) - 87
    return Int(c) - 48


def _bytes() raises -> List[UInt8]:
    var hx = WASM_HEX.as_bytes()
    var out = List[UInt8](length=WASM_LEN, fill=UInt8(0))
    for i in range(WASM_LEN):
        out[i] = UInt8(_hexval(hx[2 * i]) * 16 + _hexval(hx[2 * i + 1]))
    return out^


def test_module_shape() raises:
    var mod = parse_module(_bytes())
    # 5 imported functions and 1,086 defined ones.
    assert_equal(len(mod.func_np), 1091)
    assert_equal(len(mod.func_entry), 1091)
    assert_equal(len(mod.global_init), 147)
    assert_equal(mod.mem_pages, 2)
    assert_equal(Int(mod.global_init[145]), 86016)


def test_entry_exports() raises:
    var m = wasm_new()
    assert_equal(len(m.globals), 147)
    assert_equal(Int(m.globals[145]), 86016)


def test_highlight_rust_main() raises:
    var h = Highlighter()
    var text = "fn main() {}"
    var src = List[UInt8]()
    for b in text.as_bytes():
        src.append(b)
    var runs = h.highlight(lang_from_name("rust").value(), src)
    assert_true(len(runs) > 0)
    assert_equal(runs[len(runs) - 1].end, 12)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
