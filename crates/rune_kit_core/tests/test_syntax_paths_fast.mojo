# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/syntax/paths_fast_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast tests of syntax/paths (step 138.6, 4 upstream tests): FNV digests, block layout, value
checkpoints, the synthetic front-coded escape round trip, and lookup edge cases."""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_kit_core.syntax.paths import (
    KEY_BLOCK_SIZE,
    KEY_SUFFIX_ESCAPE,
    MAX_KEY_LEN,
    NON_CODE_COUNT,
    PATH_COUNT,
    PATH_UPPER_END,
    PATH_UPPER_START,
    PATH_VAL_COUNT,
    VAL_BLOCK_SIZE,
    FrontCoded,
    is_code_extension,
    lang_for_path,
    lookup_lower,
    lookup_name,
    non_code_keys,
    pack_front_coded,
    path_keys,
    path_val,
    path_val_ids,
    path_vals_pool,
    pack_val_index,
    path_val_offs,
    val_by_id,
    front_coded_suffix_len,
)

comptime FNV_OFFSET_BASIS: UInt64 = 0xCBF29CE484222325
comptime FNV_PRIME: UInt64 = 0x100000001B3

# FNV-1a 64-bit digest over all 357 (key, 0x00, value, 0x00) pairs in PATH_KEYS.
comptime EXPECTED_PATHS_FNV1A: UInt64 = 0x3F121281390BE578
# FNV-1a 64-bit digest over all 187 (ext, 0x00) entries in NON_CODE.
comptime EXPECTED_NON_CODE_FNV1A: UInt64 = 0x139EF5AFA7A54C78


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _str(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def _take(b: List[UInt8], n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(b[i])
    return out^


def _zeros() -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(MAX_KEY_LEN):
        out.append(0)
    return out^


def _cmp(a: List[UInt8], b: List[UInt8]) -> Int:
    var n = min(len(a), len(b))
    for i in range(n):
        if a[i] != b[i]:
            if a[i] < b[i]:
                return -1
            return 1
    if len(a) < len(b):
        return -1
    if len(a) > len(b):
        return 1
    return 0


def _same(a: List[UInt8], b: List[UInt8]) -> Bool:
    return _cmp(a, b) == 0


def _show(o: Optional[String]) -> String:
    if o:
        return o.value()
    return String("<none>")


def _fnv_update(hash: UInt64, bytes: List[UInt8]) -> UInt64:
    var h = hash
    for b in bytes:
        h = h ^ UInt64(b)
        h = h * FNV_PRIME
    return h


def _fnv_update_one(hash: UInt64, b: UInt8) -> UInt64:
    var h = hash ^ UInt64(b)
    return h * FNV_PRIME


def _assert_front_coded_layout(name: String, table: FrontCoded) raises:
    var count = len(table.headers)
    assert_equal(len(table.block_offs), (count + KEY_BLOCK_SIZE - 1) // KEY_BLOCK_SIZE, name)
    assert_equal(table.block_offs[0], 0, name + " first block must start at 0")
    var pos = 0
    var prev_len = 0
    var buf = _zeros()
    var prev = _zeros()
    for block in range(len(table.block_offs)):
        assert_equal(table.block_offs[block], pos, name + " block offset drift")
        var start_idx = block * KEY_BLOCK_SIZE
        var end_idx = min(start_idx + KEY_BLOCK_SIZE, count)
        for idx in range(start_idx, end_idx):
            var span = table.decode_span(idx, pos)
            var shared = span[0]
            var suffix_len = span[1]
            var suffix_start = span[2]
            assert_true(shared <= 15, name + " shared prefix overflow")
            assert_true(suffix_len >= 1, name + " empty suffix")
            var ln = shared + suffix_len
            assert_true(ln <= MAX_KEY_LEN, name + " key length overflow")
            var suffix_end = suffix_start + suffix_len
            assert_true(suffix_end <= len(table.suffixes), name + " suffix out of bounds")
            if idx == start_idx:
                assert_equal(shared, 0, name + " block head must restart at shared=0")
            else:
                assert_true(shared <= prev_len, name + " shared exceeds prev")
            for k in range(suffix_len):
                buf[shared + k] = table.suffixes[suffix_start + k]
            pos = suffix_end
            var cur = _take(buf, ln)
            if idx == start_idx:
                assert_true(_same(table.block_first(block), cur), name + " block_first")
            if idx > 0:
                assert_true(_cmp(_take(prev, prev_len), cur) < 0, name + " out of order")
            assert_equal(table.find(cur), idx, name + " find mismatch")
            prev = _zeros()
            for k in range(ln):
                prev[k] = cur[k]
            prev_len = ln
    assert_equal(pos, len(table.suffixes), name + " trailing suffix bytes")


def test_digests_and_block_layout_match_origin() raises:
    var paths = path_keys()
    var non_code = non_code_keys()
    _assert_front_coded_layout("PATH_KEYS", paths)
    _assert_front_coded_layout("NON_CODE_KEYS", non_code)

    var buf = _zeros()
    var paths_hash = FNV_OFFSET_BASIS
    for idx in range(PATH_COUNT):
        var ln = paths.decode_at(idx, buf)
        paths_hash = _fnv_update(paths_hash, _take(buf, ln))
        paths_hash = _fnv_update_one(paths_hash, 0)
        paths_hash = _fnv_update(paths_hash, _bytes(path_val(idx)))
        paths_hash = _fnv_update_one(paths_hash, 0)
    assert_equal(paths_hash, EXPECTED_PATHS_FNV1A, "PATH_KEYS digest drifted")

    var nc_hash = FNV_OFFSET_BASIS
    for idx in range(NON_CODE_COUNT):
        var ln = non_code.decode_at(idx, buf)
        nc_hash = _fnv_update(nc_hash, _take(buf, ln))
        nc_hash = _fnv_update_one(nc_hash, 0)
    assert_equal(nc_hash, EXPECTED_NON_CODE_FNV1A, "NON_CODE_KEYS digest drifted")


def test_val_checkpoints_and_boundaries() raises:
    assert_equal(val_by_id(0), "")
    var pool = _bytes(path_vals_pool())
    var vi = pack_val_index(path_val_offs(), PATH_VAL_COUNT - 1)
    var running = 0
    for slot in range(len(vi.lens)):
        var length = vi.lens[slot]
        assert_true(length >= 1, "zero-length value")
        if slot % VAL_BLOCK_SIZE == 0:
            assert_equal(vi.block_offs[slot // VAL_BLOCK_SIZE], running, "value checkpoint drift")
        var s = val_by_id(slot + 1)
        assert_equal(s.byte_length(), length)
        assert_equal(s, _str(_slice_bytes(pool, running, running + length)))
        running += length
    assert_equal(running, len(pool))
    assert_equal(len(vi.lens) + 1, PATH_VAL_COUNT)


def _slice_bytes(pool: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(a, b):
        out.append(pool[i])
    return out^


def test_front_coded_escape_and_shared_clamp_round_trip() raises:
    var pool = _bytes(
        "0123456789abcdef"
        + "0123456789abcdeg"
        + "123456789abcdef"
        + "aaaaaaaaaaaaaaaaa111"
        + "aaaaaaaaaaaaaaaaa222"
        + "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    )
    var offs = List[Int]()
    for v in [0, 16, 32, 47, 67, 87, 119]:
        offs.append(v)
    var suf_len = front_coded_suffix_len(pool, offs, 6)
    var packed = pack_front_coded(pool, offs, 6)

    assert_equal(suf_len, 92)
    assert_equal(Int(packed.headers[0]) & KEY_SUFFIX_ESCAPE, KEY_SUFFIX_ESCAPE)
    assert_equal(Int(packed.suffixes[0]), 16)
    assert_equal(Int(packed.headers[1]), 15 << 4)
    assert_equal(Int(packed.headers[2]), 14)
    assert_equal(Int(packed.headers[3]) & KEY_SUFFIX_ESCAPE, KEY_SUFFIX_ESCAPE)
    assert_equal(Int(packed.headers[4]), (15 << 4) | 4)
    assert_equal(Int(packed.headers[5]) & KEY_SUFFIX_ESCAPE, KEY_SUFFIX_ESCAPE)

    _assert_front_coded_layout("SYNTH", packed)
    for i in range(6):
        var key = _slice_bytes(pool, offs[i], offs[i + 1])
        assert_equal(packed.find(key), i)
    assert_equal(packed.find(_bytes("0123456789abcdee")), -1)
    assert_equal(packed.find(_bytes("0123456789abcdeh")), -1)
    assert_equal(packed.find(_bytes("aaaaaaaaaaaaaaaaa112")), -1)
    assert_equal(packed.find(_bytes("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbc")), -1)


def test_lookup_edges_lengths_and_case_folding() raises:
    var long_alpha = String("a") * (MAX_KEY_LEN + 1)
    var long_digits = String("9") * (MAX_KEY_LEN + 4)
    var long_backup = long_alpha + "~"
    assert_equal(_show(lookup_name("")), "<none>")
    assert_equal(_show(lookup_name(long_alpha)), "<none>")
    assert_equal(_show(lookup_lower("")), "<none>")
    assert_equal(_show(lookup_lower(long_alpha)), "<none>")
    assert_true(is_code_extension(_bytes(long_alpha)))
    assert_false(is_code_extension(_bytes(long_digits)))
    assert_false(is_code_extension(_bytes(long_backup)))

    # Boundaries around block 0, trailing emoji key, and uppercase fallback range.
    assert_equal(_show(lookup_name("0")), "<none>")
    assert_equal(_show(lookup_name("1c")), "bsl")
    assert_equal(_show(lookup_name("1d")), "<none>")
    assert_equal(_show(lookup_name("\U0001F525")), "python")
    assert_equal(_show(lookup_lower("\U0001F525")), "python")
    assert_equal(_show(lookup_name("\U0001F526")), "<none>")
    assert_equal(_show(lang_for_path("src/main.\U0001F525")), "python")
    assert_equal(_show(lang_for_path(".env.production")), "<none>")
    assert_equal(_show(lang_for_path("dir\\subdir\\App.COMPONENT.TS")), "angular-ts")
    assert_equal(_show(lang_for_path("LICENSE.MIT")), "<none>")
    assert_equal(_show(lang_for_path("dir/")), "<none>")

    var paths = path_keys()
    var buf = _zeros()
    for idx in range(PATH_UPPER_START, PATH_UPPER_END):
        var ln = paths.decode_at(idx, buf)
        if ln > 1:
            var key = _str(_take(buf, ln))
            var expected = path_val(idx)
            var lower = List[UInt8]()
            var upper = List[UInt8]()
            for b in _take(buf, ln):
                if b >= 65 and b <= 90:
                    lower.append(b + 32)
                else:
                    lower.append(b)
                if b >= 97 and b <= 122:
                    upper.append(b - 32)
                else:
                    upper.append(b)
            assert_equal(_show(lookup_name(_str(lower))), expected, "lower " + key)
            assert_equal(_show(lookup_name(_str(upper))), expected, "upper " + key)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
