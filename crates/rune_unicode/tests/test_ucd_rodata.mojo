# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/tests/ucd_conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`rodata_budget_within_68_kib`: the Mojo tables are hex strings of the same bytes as the Rust
statics, so their summed byte size must equal Rust's `TABLES_RODATA_BYTES` (66,096, measured with
a scratch Rust crate) once the 213-byte Rust-only `SINGLE_SCRIPT` array and the line-break pair
table at Rust's packed size (49 u128 = 784 bytes; Mojo stores 2,401 unpacked one-byte cells, so
its real footprint is 1,617 bytes larger) are added, and stay within the 68 KiB budget. `size_of::<CharProps>() == 8` is checked via the `UInt64` backing."""
from std.sys import size_of
from std.testing import assert_equal, assert_true, TestSuite
from rune_unicode.tables import (
    ASCII_PROPS, BMP_IDX1, SUPP_IDX1, SUPP_IDX2, PLANE14_IDX1, STAGE2, PROPS_DICT,
    SCRIPT_ISO15924, SCRIPT_EXT_META, SCRIPT_EXT_OFF, SCRIPT_EXT_POOL, BIDI_MIRROR_BRACKETS,
    BIDI_MIRROR_OVERFLOW, CCC_RANGES, DECOMP_CJK_BMP, DECOMP_CJK_SUPP, DECOMP_BMP1_KEYS,
    DECOMP_BMP1_VALS, DECOMP_SUPP1, DECOMP_BMP2_KEYS, DECOMP_BMP2_VALS, DECOMP_SUPP2,
    COMP_BMP_KEYS, COMP_BMP_VALS, COMP_SUPP, LB_PAIR_CELLS,
)
from rune_unicode.props import CharProps

comptime RUST_TABLES_RODATA_BYTES = 66096
comptime RUST_SINGLE_SCRIPT_BYTES = 213
comptime RUST_LB_PAIR_TABLE_BYTES = 784


def table_bytes() -> Int:
    var n = 0
    n += ASCII_PROPS.byte_length() + BMP_IDX1.byte_length() + SUPP_IDX1.byte_length()
    n += SUPP_IDX2.byte_length() + PLANE14_IDX1.byte_length() + STAGE2.byte_length()
    n += PROPS_DICT.byte_length() + SCRIPT_ISO15924.byte_length()
    n += SCRIPT_EXT_META.byte_length() + SCRIPT_EXT_OFF.byte_length() + SCRIPT_EXT_POOL.byte_length()
    n += BIDI_MIRROR_BRACKETS.byte_length() + BIDI_MIRROR_OVERFLOW.byte_length()
    n += CCC_RANGES.byte_length() + DECOMP_CJK_BMP.byte_length() + DECOMP_CJK_SUPP.byte_length()
    n += DECOMP_BMP1_KEYS.byte_length() + DECOMP_BMP1_VALS.byte_length() + DECOMP_SUPP1.byte_length()
    n += DECOMP_BMP2_KEYS.byte_length() + DECOMP_BMP2_VALS.byte_length() + DECOMP_SUPP2.byte_length()
    n += COMP_BMP_KEYS.byte_length() + COMP_BMP_VALS.byte_length() + COMP_SUPP.byte_length()
    return n // 2  # two hex digits per byte


def test_rodata_budget_within_68_kib() raises:
    assert_equal(size_of[CharProps](), 8)
    assert_equal(LB_PAIR_CELLS.byte_length() // 2, 2401)
    var total = table_bytes() + RUST_SINGLE_SCRIPT_BYTES + RUST_LB_PAIR_TABLE_BYTES
    print("TABLES_RODATA_BYTES =", total)
    assert_equal(total, RUST_TABLES_RODATA_BYTES)
    assert_true(total <= 68 * 1024)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
