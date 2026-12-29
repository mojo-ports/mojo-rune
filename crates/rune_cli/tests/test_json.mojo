# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/json.rs (parse_doc_slice)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_cli.json import parse_doc_slice
from rune_json.cursor import node_get, node_is_object, node_as_i64


def text_bytes(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in text.as_bytes():
        out.append(b)
    return out^


def test_parse_doc_slice_reads_object_fields() raises:
    var tape = parse_doc_slice(text_bytes(String('{"b": 2, "a": 1}')))
    assert_true(node_is_object(tape, 0))
    var a = node_get(tape, 0, String("a"))
    assert_true(Bool(a))
    assert_equal(node_as_i64(tape, a.value()).value(), 1)


def test_parse_doc_slice_rejects_invalid_utf8() raises:
    var bytes = List[UInt8]()
    bytes.append(UInt8(0x7B))
    bytes.append(UInt8(0xFF))
    bytes.append(UInt8(0x7D))
    var failed = False
    try:
        _ = parse_doc_slice(bytes)
    except:
        failed = True
    assert_true(failed)


def test_parse_doc_slice_rejects_malformed_json() raises:
    var failed = False
    try:
        _ = parse_doc_slice(text_bytes(String("{")))
    except:
        failed = True
    assert_true(failed)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
