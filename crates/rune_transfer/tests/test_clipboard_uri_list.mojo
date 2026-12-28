# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/uri_list_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# The upstream `windows_drive_paths_lose_the_authority_slash` test is `cfg(not(unix))` and is not
# compiled on macOS, so it is not ported here.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.clipboard.uri_list import (
    encode,
    encode_url,
    file_path,
    parse,
    parse_first_url,
    percent_encode_non_ascii,
    sanitize_url,
    sanitize_url_title,
)


def _b(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _bytes_eq(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for k in range(len(a)):
        if a[k] != b[k]:
            return False
    return True


def _paths_eq(a: List[List[UInt8]], b: List[List[UInt8]]) -> Bool:
    if len(a) != len(b):
        return False
    for k in range(len(a)):
        if not _bytes_eq(a[k], b[k]):
            return False
    return True


def _as_text(b: List[UInt8]) -> String:
    return String(StringSpan(unsafe_from_utf8=b))


def test_encodes_absolute_paths_and_skips_the_rest() raises:
    var paths: List[List[UInt8]] = [
        _b("/home/user/My File #1?.txt"),
        _b("/tmp/100%_done.png"),
        _b("/tmp/caf\u00e9.txt"),
        _b("relative/ignored.txt"),
        _b(""),
    ]
    var encoded = encode(paths)
    assert_equal(
        _as_text(encoded),
        "file:///home/user/My%20File%20%231%3F.txt\r\nfile:///tmp/100%25_done.png\r\nfile:///tmp/caf%C3%A9.txt\r\n",
    )


def test_roundtrips_paths_with_unsafe_bytes() raises:
    var paths: List[List[UInt8]] = [
        _b("/home/user/My File #1?.txt"),
        _b("/tmp/100%_done.png"),
        _b("/tmp/a+b=c;d,e@f"),
    ]
    assert_true(_paths_eq(parse(encode(paths)), paths))


def test_parses_crlf_lf_comments_and_trailing_nuls() raises:
    var payload = _b("# a comment\r\n\r\nfile:///tmp/one.txt\r\n   # indented comment\nfile://localhost/tmp/two.txt\r\n\0\0")
    var want: List[List[UInt8]] = [_b("/tmp/one.txt"), _b("/tmp/two.txt")]
    assert_true(_paths_eq(parse(payload), want))
    assert_equal(len(parse(_b("\0\0"))), 0)
    assert_equal(len(parse(_b("\r\n\n# only comments\r\n"))), 0)


def test_refuses_foreign_hosts_other_schemes_and_bad_escapes() raises:
    assert_equal(len(parse(_b("file://other-host/tmp/x\r\n"))), 0)
    assert_equal(len(parse(_b("https://example.com/x\r\n"))), 0)
    assert_equal(len(parse(_b("/tmp/plain\r\n"))), 0)
    assert_equal(len(parse(_b("file:///tmp/%zz\r\n"))), 0, "malformed escape drops the line")
    assert_equal(len(parse(_b("file:///tmp/%00\r\n"))), 0, "NUL")
    var mixed: List[List[UInt8]] = [_b("/tmp/ok")]
    assert_true(_paths_eq(parse(_b("file:///tmp/ok\r\nfile:///tmp/%zz\r\n")), mixed))


def test_drops_query_and_fragment_after_the_path() raises:
    assert_equal(_as_text(file_path(_b("file:///tmp/x?query#frag")).value()), "/tmp/x")
    assert_equal(_as_text(file_path(_b("FILE://localhost/tmp/x")).value()), "/tmp/x")
    assert_equal(_as_text(file_path(_b("file:///tmp/a%20b.txt")).value()), "/tmp/a b.txt")
    assert_equal(_as_text(file_path(_b("file:///")).value()), "/")
    assert_false(Bool(file_path(_b("file:"))))
    assert_false(Bool(file_path(_b("myapp://open"))))


def test_decodes_non_utf8_unix_paths() raises:
    var paths = parse(_b("file:///tmp/%FFname\r\n"))
    assert_equal(len(paths), 1)
    var want: List[UInt8] = [47, 116, 109, 112, 47, 255, 110, 97, 109, 101]
    assert_true(_bytes_eq(paths[0], want))


def test_sanitize_url_accepts_web_and_custom_schemes_and_rejects_unsafe_or_malformed() raises:
    var accepted: List[Tuple[String, String]] = [
        ("https://example.com", "https://example.com"),
        ("  https://example.com/docs?q=1#top  ", "https://example.com/docs?q=1#top"),
        ("http://localhost:8080/a", "http://localhost:8080/a"),
        ("https://[::1]:8080/path", "https://[::1]:8080/path"),
        ("https://example.com/caf\u00e9", "https://example.com/caf\u00e9"),
        ("mailto:hello@example.com", "mailto:hello@example.com"),
        ("sftp://host/file.txt", "sftp://host/file.txt"),
        ("my-app+v2.0://open/item?id=42", "my-app+v2.0://open/item?id=42"),
    ]
    for pair in accepted:
        var got = sanitize_url(pair[0])
        assert_true(Bool(got), pair[0])
        assert_equal(got.value(), pair[1], pair[0])

    var oversized = "https://example.com/" + "a" * 16384
    var rejected: List[String] = [
        "",
        "   ",
        "example.com",
        "//example.com/scheme-relative",
        "https:",
        "https://",
        "https:///missing-host",
        "https://example.com/a b",
        "\thttps://example.com",
        "https://example.com\n",
        "https://example.com\r",
        "https://example.com\r\n",
        "\r\nhttps://example.com",
        "https://example.com/\r\nhttps://evil.example",
        "https://example.com/\nfoo",
        "https://example.com/\0hidden",
        "https://example.com/\tfoo",
        "C:/Windows/System32",
        "file:///etc/passwd",
        "FILE://localhost/tmp/a.txt",
        "javascript:alert(1)",
        "JavaScript:void(0)",
        "vbscript:msgbox(1)",
        "1http://bad-scheme.example",
        oversized,
    ]
    for bad in rejected:
        assert_false(Bool(sanitize_url(bad)), "expected rejection for " + bad)


def test_sanitize_url_title_normalizes_whitespace_strips_controls_and_caps_length() raises:
    var title = sanitize_url_title("  Rune\r\n\tDocs\0  ")
    assert_true(Bool(title))
    assert_equal(title.value(), "Rune Docs")
    assert_false(Bool(sanitize_url_title("   \n\t\0  ")))

    var long = "\u00e9" * 1024
    var capped = sanitize_url_title(long)
    assert_true(Bool(capped), "non-empty capped title")
    assert_true(capped.value().byte_length() <= 1024)
    assert_equal(capped.value(), "\u00e9" * 512)


def test_encode_url_parse_first_url_and_percent_encode_non_ascii() raises:
    var encoded = encode_url("  https://example.com/guide?a=1#s  ")
    assert_true(Bool(encoded))
    assert_true(_bytes_eq(encoded.value(), _b("https://example.com/guide?a=1#s\r\n")))
    var first = parse_first_url(encoded.value())
    assert_true(Bool(first))
    assert_equal(first.value(), "https://example.com/guide?a=1#s")
    assert_false(Bool(encode_url("file:///tmp/a.txt")))
    assert_false(Bool(encode_url("javascript:alert(1)")))

    var multi = _b("# Rune docs\r\n\r\nfile:///tmp/local.txt\r\nhttps://example.com/first\r\nhttps://example.com/second\r\n\0\0")
    assert_equal(parse_first_url(multi).value(), "https://example.com/first")
    assert_false(Bool(parse_first_url(_b("file:///tmp/only-file.txt\r\n"))))
    assert_false(Bool(parse_first_url(_b("# only comments\r\n\0"))))

    assert_equal(percent_encode_non_ascii("https://example.com/ascii"), "https://example.com/ascii")
    assert_equal(percent_encode_non_ascii("https://example.com/caf\u00e9"), "https://example.com/caf%C3%A9")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
