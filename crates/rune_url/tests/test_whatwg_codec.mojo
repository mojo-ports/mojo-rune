# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/tests/whatwg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Percent-encoding, percent-decoding and application/x-www-form-urlencoded conformance tests.

Deviations (step 54): Rust Cow borrowed/owned checks are not ported (Strings only). The
`*_into` and Drop-based query write-back are checked through `commit_query`.
"""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_url.form import FormPair, Serializer, byte_serialize, encode_pairs, form_parse
from rune_url.lib import parse, parse_with_params, query_pairs
from rune_url.mutate import commit_query, query_pairs_mut
from rune_url.percent import (
    AsciiSet,
    COMPONENT,
    CONTROLS,
    FRAGMENT,
    NON_ALPHANUMERIC,
    PATH,
    PATH_SEGMENT,
    QUERY,
    SPECIAL_QUERY,
    UNRESERVED,
    USERINFO,
    percent_decode,
    percent_decode_lossy,
    percent_decode_utf8,
    percent_encode,
    percent_encode_byte,
    utf8_percent_encode,
)


def pair_text(pairs: List[FormPair]) -> String:
    var out = String()
    for i in range(len(pairs)):
        out += "[" + pairs[i].name + "=" + pairs[i].value + "]"
    return out^


def test_percent_encoding_and_decoding() raises:
    assert_equal(percent_encode_byte(0x00), "%00")
    assert_equal(percent_encode_byte(0x20), "%20")
    assert_equal(percent_encode_byte(0xAB), "%AB")
    assert_equal(percent_encode_byte(0xFF), "%FF")

    assert_equal(utf8_percent_encode("hello world! <`>", FRAGMENT), "hello%20world!%20%3C%60%3E")
    assert_equal(utf8_percent_encode("a 'b' #c", QUERY), "a%20'b'%20%23c")
    assert_equal(utf8_percent_encode("a 'b' #c", SPECIAL_QUERY), "a%20%27b%27%20%23c")
    assert_equal(utf8_percent_encode("a?b^c{d}e/f", PATH), "a%3Fb%5Ec%7Bd%7De/f")
    assert_equal(utf8_percent_encode("a/b%c", PATH_SEGMENT), "a%2Fb%25c")
    assert_equal(utf8_percent_encode("u:p@h", USERINFO), "u%3Ap%40h")
    assert_equal(utf8_percent_encode("a+b=c&d,e$f", COMPONENT), "a%2Bb%3Dc%26d%2Ce%24f")
    assert_equal(utf8_percent_encode("a-b_c.d~e!1", UNRESERVED), "a-b_c.d~e%211")
    assert_equal(utf8_percent_encode("Az09-_", NON_ALPHANUMERIC), "Az09%2D%5F")
    assert_equal(utf8_percent_encode("caf\u00e9", CONTROLS), "caf%C3%A9")

    # Custom set: x and y added, then y removed, so only x is encoded.
    var custom = AsciiSet(SIMD[DType.uint32, 4](0, 0, 0, 0)).add(120).add(121).remove(121)
    var xyz = "xyz".as_bytes()
    assert_equal(percent_encode(xyz, custom), "%78yz")

    # Rust Cow borrowed/owned is not observable here: both are plain Strings.
    assert_equal(utf8_percent_encode("plain", CONTROLS), "plain")
    assert_equal(utf8_percent_encode("a b", FRAGMENT), "a%20b")

    assert_equal(percent_decode_utf8("plain%zz%2".as_bytes()), "plain%zz%2")
    assert_equal(percent_decode_utf8("caf%C3%a9%20ok".as_bytes()), "caf\u00e9 ok")
    var failed = False
    try:
        _ = percent_decode_utf8("%FF".as_bytes())
    except:
        failed = True
    assert_true(failed)
    assert_equal(percent_decode_lossy("a%FFb".as_bytes()), "a\ufffdb")
    var raw = percent_decode("%00%7F%80".as_bytes())
    assert_equal(len(raw), 3)
    assert_equal(raw[0], 0)
    assert_equal(raw[1], 0x7F)
    assert_equal(raw[2], 0x80)


def test_form_urlencoded_parse_and_serialize() raises:
    var ser = Serializer(String(), 0)
    ser.append_pair("foo", "bar & baz")
    ser.append_pair("star", "*-._~!")
    ser.append_key_only("flag")
    ser.append_pair("utf8", "caf\u00e9")
    var encoded = ser.finish()
    assert_equal(encoded, "foo=bar+%26+baz&star=*-._%7E%21&flag&utf8=caf%C3%A9")

    var parsed = form_parse(encoded.as_bytes())
    assert_equal(
        pair_text(parsed),
        "[foo=bar & baz][star=*-._~!][flag=][utf8=caf\u00e9]",
    )

    var skipped = form_parse("&&a=1&b&&c=d=e&".as_bytes())
    assert_equal(pair_text(skipped), "[a=1][b=][c=d=e]")

    assert_equal(byte_serialize("a b+c".as_bytes()), "a+b%2Bc")

    var kv = List[FormPair]()
    kv.append(FormPair("k", "v 1"))
    assert_equal(encode_pairs(kv), "k=v+1")

    var pairs = List[FormPair]()
    pairs.append(FormPair("q", "hello world"))
    var url = parse_with_params("https://example.com/search", pairs)
    assert_equal(url.serialization, "https://example.com/search?q=hello+world")

    var q = query_pairs_mut(url)
    q.append_pair("page", "2")
    commit_query(url, q)
    assert_equal(url.serialization, "https://example.com/search?q=hello+world&page=2")
    assert_equal(len(query_pairs(url)), 2)

    var cleared = query_pairs_mut(url)
    cleared.clear()
    commit_query(url, cleared)
    assert_equal(url.serialization, "https://example.com/search")
    assert_false(Bool(url.query()))

    var prefixed = String("https://example.com/search?")
    var start = prefixed.byte_length()
    var suffix = Serializer(prefixed^, start)
    suffix.append_pair("a", "1")
    suffix.clear()
    suffix.append_pair("b", "2")
    assert_equal(suffix.finish(), "https://example.com/search?b=2")


def test_form_for_suffix_rejects_non_char_boundary() raises:
    var message = String()
    try:
        _ = Serializer(String("caf\u00e9"), 4)
    except e:
        message = String(e)
    assert_true("start_position" in message)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
