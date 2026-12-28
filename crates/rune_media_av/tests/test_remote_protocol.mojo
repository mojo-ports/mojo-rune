# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/remote/protocol_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_media_av.remote.mod import RemoteError
from rune_media_av.remote.protocol import (
    BODY_FULL,
    BODY_PARTIAL,
    BODY_UNSATISFIABLE,
    ByteRange,
    ContentRange,
    Header,
    ResourceValidators,
    ValidatedRangeBody,
    infer_mime_and_ext,
    parse_retry_after_secs,
    validate_range_response,
)


def hdr(name: String, value: String) -> Header:
    return Header(name, value)


def bytes_of(n: Int, v: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(v)
    return out^


def test_byte_range_format_parse_and_bounds() raises:
    var range = ByteRange.from_offset_len(1024, 512)
    assert_equal(range.start(), 1024)
    assert_equal(range.end(), 1535)
    assert_equal(range.end_exclusive(), 1536)
    assert_equal(range.len(), 512)
    assert_false(range.is_empty())
    assert_equal(range.to_header_value(), "bytes=1024-1535")
    assert_true(ByteRange.parse_header_value("bytes=1024-1535") == range)

    var failed = False
    try:
        _ = ByteRange.new(10, 5)
    except:
        failed = True
    assert_true(failed)

    failed = False
    try:
        _ = ByteRange.new(0, 18446744073709551615)
    except:
        failed = True
    assert_true(failed)

    failed = False
    try:
        _ = ByteRange.from_offset_len(0, 0)
    except:
        failed = True
    assert_true(failed)

    failed = False
    try:
        _ = ByteRange.from_offset_len(18446744073709551615, 2)
    except:
        failed = True
    assert_true(failed)

    failed = False
    try:
        _ = ByteRange.parse_header_value("items=0-10")
    except:
        failed = True
    assert_true(failed)


def test_content_range_strict_parsing() raises:
    var a = ContentRange.parse("bytes 0-1023/4096")
    assert_true(a == ContentRange.bytes(0, 1023, True, 4096))
    var b = ContentRange.parse("BYTES 100-199/*")
    assert_true(b == ContentRange.bytes(100, 199, False, 0))
    var c = ContentRange.parse("bytes */4096")
    assert_true(c == ContentRange.unsatisfied_total(4096))

    var bad = List[String]()
    bad.append("")
    bad.append("items 0-10/20")
    bad.append("bytes 10-5/20")
    bad.append("bytes 0-20/20")
    bad.append("bytes 0-10/0")
    bad.append("bytes 0-10/20 extra")
    bad.append("bytes -10/20")
    bad.append("bytes abc-def/20")
    for s in bad:
        var failed = False
        try:
            _ = ContentRange.parse(s)
        except:
            failed = True
        assert_true(failed)


def test_validators_handle_strong_vs_weak_etag_and_detect_mutation() raises:
    var headers_strong = List[Header]()
    headers_strong.append(hdr("ETag", "\"sha256-v1\""))
    headers_strong.append(hdr("Last-Modified", "Wed, 21 Oct 2025 07:28:00 GMT"))
    headers_strong.append(hdr("Accept-Ranges", "bytes"))
    var pinned = ResourceValidators.from_headers(headers_strong)
    assert_true(pinned.is_strong_etag())
    assert_equal(pinned.if_range_value().value(), "\"sha256-v1\"")
    assert_true(pinned.has_accept_ranges)
    assert_true(pinned.accept_ranges_bytes)

    # Identical validator merges cleanly.
    pinned.verify_and_merge(ResourceValidators.from_headers(headers_strong))

    # Mutated ETag triggers ValidatorMismatch.
    var headers_v2 = List[Header]()
    headers_v2.append(hdr("ETag", "\"sha256-v2\""))
    var failed = False
    try:
        pinned.verify_and_merge(ResourceValidators.from_headers(headers_v2))
    except e:
        failed = True
        assert_equal(e.kind, "ValidatorMismatch")
    assert_true(failed)

    # Weak ETag must not be emitted in If-Range; falls back to Last-Modified.
    var weak_headers = List[Header]()
    weak_headers.append(hdr("ETag", "W/\"weak-1\""))
    weak_headers.append(hdr("Last-Modified", "Wed, 21 Oct 2025 07:28:00 GMT"))
    var weak = ResourceValidators.from_headers(weak_headers)
    assert_false(weak.is_strong_etag())
    assert_equal(weak.if_range_value().value(), "Wed, 21 Oct 2025 07:28:00 GMT")


def test_validates_206_partial_truncated_200_and_416_responses() raises:
    var req = ByteRange.new(0, 99)

    # Clean 206.
    var headers_206 = List[Header]()
    headers_206.append(hdr("Content-Range", "bytes 0-99/1000"))
    var clean = validate_range_response(
        206, headers_206, bytes_of(100, 7), req, True, 1000, 4096, 8192, True
    )
    var expected = ValidatedRangeBody(BODY_PARTIAL, 0, bytes_of(100, 7), True, 1000, False)
    assert_true(clean[0] == expected)

    # Truncated 206 (connection cut at 40 bytes).
    var trunc = validate_range_response(
        206, headers_206, bytes_of(40, 7), req, True, 1000, 4096, 8192, True
    )
    assert_equal(trunc[0].kind, BODY_PARTIAL)
    assert_true(trunc[0].truncated)

    # Oversized 206 body > Content-Range length rejected.
    var failed = False
    try:
        _ = validate_range_response(
            206, headers_206, bytes_of(101, 7), req, True, 1000, 4096, 8192, True
        )
    except e:
        failed = True
        assert_equal(e.kind, "InvalidRange")
    assert_true(failed)

    # Wrong start offset rejected.
    var wrong_start = List[Header]()
    wrong_start.append(hdr("Content-Range", "bytes 10-99/1000"))
    failed = False
    try:
        _ = validate_range_response(
            206, wrong_start, bytes_of(90, 7), req, True, 1000, 4096, 8192, True
        )
    except e:
        failed = True
        assert_equal(e.kind, "InvalidRange")
    assert_true(failed)

    # Total size drift rejected.
    failed = False
    try:
        _ = validate_range_response(
            206, headers_206, bytes_of(100, 7), req, True, 999, 4096, 8192, True
        )
    except e:
        failed = True
        assert_equal(e.kind, "SizeMismatch")
        assert_equal(e.n_limit, 999)
        assert_equal(e.n_actual, 1000)
    assert_true(failed)

    # 200 OK within cap accepted when require_range_support=false.
    var headers_200 = List[Header]()
    headers_200.append(hdr("Content-Length", "200"))
    var full = validate_range_response(
        200, headers_200, bytes_of(200, 3), req, True, 200, 4096, 1024, False
    )
    assert_equal(full[0].kind, BODY_FULL)

    # 200 OK exceeding max_full_response_bytes rejected without allocating more.
    var huge_headers = List[Header]()
    huge_headers.append(hdr("Content-Length", "50000000"))
    failed = False
    try:
        _ = validate_range_response(
            200, huge_headers, bytes_of(16, 0), req, False, 0, 4096, 1024, False
        )
    except e:
        failed = True
        assert_equal(e.kind, "PayloadTooLarge")
        assert_equal(e.n_actual, 50000000)
        assert_equal(e.n_limit, 1024)
    assert_true(failed)

    # 200 OK rejected when require_range_support=true.
    failed = False
    try:
        _ = validate_range_response(
            200, headers_200, bytes_of(200, 3), req, True, 200, 4096, 1024, True
        )
    except e:
        failed = True
        assert_equal(e.kind, "RangeUnsupported")
    assert_true(failed)

    # 416 Range Not Satisfiable parses total length.
    var headers_416 = List[Header]()
    headers_416.append(hdr("Content-Range", "bytes */512"))
    var unsat = validate_range_response(
        416, headers_416, List[UInt8](), req, True, 512, 4096, 8192, False
    )
    assert_equal(unsat[0].kind, BODY_UNSATISFIABLE)
    assert_true(unsat[0].has_total_len)
    assert_equal(unsat[0].total_len, 512)


def test_retry_after_clamping_and_mime_inference() raises:
    assert_equal(parse_retry_after_secs("3", 15).value(), 3)
    assert_equal(parse_retry_after_secs("999999", 15).value(), 15)
    assert_false(Bool(parse_retry_after_secs("-5", 15)))
    assert_false(Bool(parse_retry_after_secs("Wed, 21 Oct 2025", 15)))

    var a = infer_mime_and_ext(
        None, None, String("video/quicktime; charset=binary"), String("/a/b")
    )
    assert_equal(a[0], "video/quicktime")
    assert_equal(a[1], "mov")

    var b = infer_mime_and_ext(None, None, None, String("/media/track.m4a"))
    assert_equal(b[0], "audio/mp4")
    assert_equal(b[1], "m4a")

    var c = infer_mime_and_ext(
        String("audio/ogg"), String(".OGG"), None, String("/blob/hash")
    )
    assert_equal(c[0], "audio/ogg")
    assert_equal(c[1], "ogg")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
