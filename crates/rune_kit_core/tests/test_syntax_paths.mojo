# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-kit-core/src/syntax/paths.rs (inline tests).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inline test of syntax/paths (step 138.6, 1 upstream test): packed table invariants and round trip."""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_kit_core.syntax.paths import (
    KEY_BLOCK_SIZE,
    MAX_KEY_LEN,
    NON_CODE_COUNT,
    PATH_COUNT,
    PATH_UPPER_END,
    PATH_UPPER_START,
    PATH_VAL_COUNT,
    PATH_VAL_NONZERO,
    FrontCoded,
    is_code_extension,
    lang_for_path,
    lookup_lower,
    lookup_name,
    non_code_extensions,
    non_code_keys,
    non_code_offs,
    non_code_pool,
    path_keys,
    path_key_offs,
    path_keys_pool,
    path_val,
    path_val_ids,
    path_val_offs,
    path_vals_pool,
    pack_val_index,
    val_by_id,
)


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _slice(pool: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(a, b):
        out.append(pool[i])
    return out^


def _str(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=b)


def _show(o: Optional[String]) -> String:
    if o:
        return o.value()
    return String("<none>")


def _is_char_boundary(pool: List[UInt8], i: Int) -> Bool:
    return i == len(pool) or (pool[i] & 0xC0) != 0x80


def _assert_pool_offsets(name: String, pool: List[UInt8], offs: List[Int], strict: Bool) raises:
    assert_equal(offs[0], 0, name + " must start at 0")
    assert_equal(offs[len(offs) - 1], len(pool), name + " must end at pool len")
    for i in range(len(offs) - 1):
        var a = offs[i]
        var b = offs[i + 1]
        assert_true(a <= b, name + " offset decreased")
        assert_true(_is_char_boundary(pool, a), name + " offset not on UTF-8 boundary")
        assert_true(_is_char_boundary(pool, b), name + " offset not on UTF-8 boundary")
        if strict:
            assert_true(a < b, name + " empty entry")


def _key_string(table: FrontCoded, idx: Int) -> String:
    var buf = List[UInt8]()
    for _ in range(MAX_KEY_LEN):
        buf.append(0)
    var ln = table.decode_at(idx, buf)
    var out = List[UInt8]()
    for i in range(ln):
        out.append(buf[i])
    return _str(out)


def test_packed_path_tables_invariants_and_round_trip() raises:
    var pk_pool = _bytes(path_keys_pool())
    var pv_pool = _bytes(path_vals_pool())
    var nc_pool = _bytes(non_code_pool())
    var pk_offs = path_key_offs()
    var pv_offs = path_val_offs()
    var pvi = pack_val_index(pv_offs, PATH_VAL_NONZERO)
    var nc_offs = non_code_offs()
    var ids = path_val_ids()

    assert_equal(len(pk_offs), PATH_COUNT + 1)
    assert_equal(len(pv_offs), PATH_VAL_COUNT + 1)
    assert_equal(len(pvi.block_offs), 11)
    assert_equal(len(pvi.lens), PATH_VAL_NONZERO)
    assert_equal(len(ids), PATH_COUNT)
    assert_equal(len(nc_offs), NON_CODE_COUNT + 1)
    assert_true(PATH_UPPER_END <= KEY_BLOCK_SIZE)

    _assert_pool_offsets("PATH_KEYS_POOL", pk_pool, pk_offs, True)
    _assert_pool_offsets("PATH_VALS_POOL", pv_pool, pv_offs, False)
    _assert_pool_offsets("NON_CODE_POOL", nc_pool, nc_offs, True)

    # Value ID 0 is the empty plain-text sentinel; all remaining unique values are non-empty.
    assert_equal(val_by_id(0), "")
    for i in range(1, PATH_VAL_COUNT):
        var prev = val_by_id(i - 1)
        var curr = val_by_id(i)
        var expected = _str(_slice(pv_pool, pv_offs[i], pv_offs[i + 1]))
        assert_equal(curr, expected, "val_by_id mismatch")
        assert_true(curr.byte_length() > 0, "empty value at non-zero id")
        assert_true(prev < curr, "PATH_VALS_POOL out of order")

    var pk_table = path_keys()
    var prev_key = String("")
    for i in range(PATH_COUNT):
        assert_true(Int(ids[i]) < PATH_VAL_COUNT, "val id out of range")
        var k = _key_string(pk_table, i)
        var expected = _str(_slice(pk_pool, pk_offs[i], pk_offs[i + 1]))
        assert_equal(k, expected, "front-coded path key mismatch")
        var v = path_val(i)
        if i > 0:
            assert_true(prev_key < k, "PATH_KEYS_POOL out of order")
        var has_upper = False
        var kb = _bytes(k)
        for b in kb:
            if b >= 65 and b <= 90:
                has_upper = True
        var in_upper_range = i >= PATH_UPPER_START and i < PATH_UPPER_END
        assert_equal(has_upper, in_upper_range, "uppercase range mismatch")
        assert_equal(_show(lookup_name(k)), v, "lookup_name mismatch")
        if not has_upper:
            assert_equal(_show(lookup_lower(k)), v, "lookup_lower mismatch")
            var up = List[UInt8]()
            for b in kb:
                if b >= 97 and b <= 122:
                    up.append(b - 32)
                else:
                    up.append(b)
            assert_equal(_show(lookup_lower(_str(up))), v, "lookup_lower upper mismatch")
        prev_key = k

    # Capitalized filenames match case-insensitively when len > 1; single-letter P/R do not.
    assert_equal(_key_string(pk_table, PATH_UPPER_START), "Appraisals")
    assert_equal(_key_string(pk_table, PATH_UPPER_END - 1), "WORKSPACE")
    assert_equal(_show(lookup_name("MAKEFILE")), "makefile")
    assert_equal(_show(lookup_name("cmakelists.txt")), "cmake")
    assert_equal(_show(lookup_name("codeowners")), "")
    assert_equal(_show(lang_for_path("CODEOWNERS")), "<none>")
    assert_equal(_show(lookup_name("P")), "")
    assert_equal(_show(lookup_name("p")), "pascal")
    assert_equal(_show(lookup_name("R")), "r")
    assert_equal(_show(lookup_name("r")), "r")
    assert_equal(_show(lang_for_path("src/main.\U0001F525")), "python")
    assert_equal(_show(lang_for_path("src/file.m")), "auto")
    assert_equal(_show(lookup_name("")), "<none>")
    assert_equal(_show(lookup_name("zzzzzz")), "<none>")

    var prev_ext = String("")
    var nc_table = non_code_keys()
    for i in range(NON_CODE_COUNT):
        var ext = _key_string(nc_table, i)
        var expected = _str(_slice(nc_pool, nc_offs[i], nc_offs[i + 1]))
        assert_equal(ext, expected, "front-coded non-code mismatch")
        if i > 0:
            assert_true(prev_ext < ext, "NON_CODE_POOL out of order")
        var eb = _bytes(ext)
        assert_false(is_code_extension(eb), "expected non-code ext")
        var up = List[UInt8]()
        for b in eb:
            if b >= 97 and b <= 122:
                up.append(b - 32)
            else:
                up.append(b)
        assert_false(is_code_extension(up), "expected non-code upper")
        prev_ext = ext

    assert_true(is_code_extension(_bytes("rs")))
    assert_false(is_code_extension(_bytes("")))
    assert_false(is_code_extension(_bytes("123")))
    assert_false(is_code_extension(_bytes("rs~")))

    var listed = non_code_extensions()
    assert_equal(len(listed), NON_CODE_COUNT)
    for i in range(NON_CODE_COUNT):
        assert_equal(listed[i], _key_string(nc_table, i))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
