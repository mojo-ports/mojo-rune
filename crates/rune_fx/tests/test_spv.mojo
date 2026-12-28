# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fx/src/spv_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# `fx_spv_archive_and_table_are_valid_and_sorted`: the archive is a whole number of SPIR-V words with the magic
# and version 1.3 at each entry, the table has 11 strictly sorted entries, and registration is an idempotent no-op.
# Deviations:
# - The archive is read from the upstream crate (`upstream/.../shaders/fx_vulkan.spv`), since `spv.mojo` does not
#   copy it. Run from the repository root.
# - The 4-byte pointer alignment check is a Rust slice detail; the words are decoded from bytes here.
# - The BLAKE3 payload hash check is not ported: Mojo 1.3 std has no BLAKE3. Marker below.
# - `rune_gpu::register_builtin_spv_library` and `lookup_builtin_spv_key` are not ported (rune_gpu registry is
#   not in Mojo yet). Marker below.

from std.testing import TestSuite, assert_equal, assert_true
from std.pathlib import Path

from rune_fx.spv import LIBRARY_PATH, register_builtin_library, spv_entries

comptime UPSTREAM_ARCHIVE: String = "upstream/src/crates/rune-fx/src/" + LIBRARY_PATH
comptime SPIRV_MAGIC: UInt32 = 0x07230203
comptime SPIRV_VERSION_1_3: UInt32 = 0x00010300


def _word(bytes: List[UInt8], index: Int) -> UInt32:
    """The little-endian SPIR-V word at `index`."""
    var base = index * 4
    return (
        UInt32(bytes[base])
        | (UInt32(bytes[base + 1]) << 8)
        | (UInt32(bytes[base + 2]) << 16)
        | (UInt32(bytes[base + 3]) << 24)
    )


def test_fx_spv_archive_and_table_are_valid_and_sorted() raises:
    var bytes = Path(UPSTREAM_ARCHIVE).read_bytes()
    assert_true(len(bytes) > 1024, "fx_vulkan.spv must not be empty")
    assert_equal(len(bytes) % 4, 0, "fx_vulkan.spv length must be a multiple of 4")
    var word_count = len(bytes) // 4
    assert_equal(_word(bytes, 0), SPIRV_MAGIC)

    # MARKER (not ported): assert BLAKE3(bytes) == ARCHIVE_BLAKE3. Needs a BLAKE3 implementation in Mojo.

    var entries = spv_entries()
    assert_equal(len(entries), 11, "expected 11 precompiled rune-fx SPIR-V shaders")
    for k in range(1, len(entries)):
        assert_true(entries[k - 1].key < entries[k].key, "rune-fx SPV ENTRIES must be strictly sorted")
    for k in range(len(entries)):
        var entry = entries[k]
        var start = Int(entry.word_offset)
        var end = start + Int(entry.word_len)
        assert_true(end <= word_count, "invalid rune-fx SPV entry " + entry.key)
        assert_equal(_word(bytes, start), SPIRV_MAGIC)
        assert_equal(_word(bytes, start + 1), SPIRV_VERSION_1_3)

    # Registration must be safe and idempotent on all platforms.
    register_builtin_library()
    register_builtin_library()

    # MARKER (not ported): rune_gpu::register_builtin_spv_library(LIBRARY, ENTRIES) and the
    # lookup_builtin_spv_key check for each entry. The rune_gpu SPIR-V registry is not in Mojo yet.


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
