# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/open_url.rs (inline tests),
# copyright (c) 2026 Anomaly, MIT License.
"""Tests for the pure open_url helpers of rune_shell (step 121.2): link checks, the failure-log
redaction and the failure line. No link is opened, so these need no window server."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_shell.open_url.mod import (
    OPEN_URL_EMPTY,
    OPEN_URL_INVALID,
    OPEN_URL_UNSUPPORTED_SCHEME,
    check,
    check_href,
    check_history_url,
    check_http_url,
    check_image_url,
    check_link,
    format_failure_log,
    has_scheme,
    redact_url_for_log,
)


def test_redact_url_for_log_splits_backslash_and_validates_authority() raises:
    var cases = [
        ("https://example.com\\secret\\token", "https://example.com/<redacted>"),
        ("https://example.com\\", "https://example.com/<redacted>"),
        ("https://user:pass@example.com\\@evil", "https://example.com/<redacted>"),
        ("https://user:pass@\\evil", "<redacted>"),
        ("https://bad host.example/x", "<redacted>"),
        ("https://bad\thost.example/x", "<redacted>"),
        ("https://bad\x00host.example/x", "<redacted>"),
        ("https://bad\"host.example/x", "<redacted>"),
        ("https://bad<host.example/x", "<redacted>"),
        ("https://bad>host.example/x", "<redacted>"),
        ("https://bad`host.example/x", "<redacted>"),
        ("https://bad^host.example/x", "<redacted>"),
        ("https://bad{host.example/x", "<redacted>"),
        ("https://bad|host.example/x", "<redacted>"),
        ("https://bad}host.example/x", "<redacted>"),
        ("https://example.com:99999/secret", "<redacted>"),
        ("https://example.com:abc/secret", "<redacted>"),
        ("https://example.com:/secret", "<redacted>"),
        ("https://.example.com/secret", "<redacted>"),
        ("https://a..b.example/secret", "<redacted>"),
        ("https://example.com%2fsecret", "<redacted>"),
        ("https://[::1/secret", "<redacted>"),
        ("https://a:b:c/secret", "<redacted>"),
        ("https://@example.com/secret", "https://example.com/<redacted>"),
        ("http://münchen.de/straße?token=secret", "http://münchen.de/<redacted>"),
        ("https://[::1]:8443/secret", "https://[::1]:8443/<redacted>"),
        ("https://example.com/", "https://example.com/"),
        ("https://example.com:443", "https://example.com:443"),
        ("mailto:user@example.com?body=secret", "mailto:<redacted>"),
        ("tel:+1-415-555-0101", "tel:<redacted>"),
        ("TEL:+14155550101", "tel:<redacted>"),
        ("sms:+14155550101?body=secret", "sms:<redacted>"),
        ("SMS:+14155550101", "sms:<redacted>"),
    ]
    for row in cases:
        var raw = row[0]
        var want = row[1]
        assert_equal(redact_url_for_log(raw), want)


def test_tel_and_sms_rejected_for_image_and_history_urls() raises:
    var cases = [
        ("mailto:a@example.com", OPEN_URL_UNSUPPORTED_SCHEME, "mailto"),
        ("tel:+1-415-555-0101", OPEN_URL_UNSUPPORTED_SCHEME, "tel"),
        ("sms:+14155550101?body=Join%20me", OPEN_URL_UNSUPPORTED_SCHEME, "sms"),
    ]
    for row in cases:
        var raw = row[0]
        for checked in [check_image_url(raw), check_history_url(raw)]:
            assert_false(checked.ok)
            assert_equal(checked.error.kind, row[1])
            assert_equal(checked.error.text, row[2])


def test_check_empty_and_invalid_links() raises:
    assert_equal(check("   ").error.kind, OPEN_URL_EMPTY)
    assert_equal(check("https://a b.example/").error.kind, OPEN_URL_INVALID)
    assert_equal(check("https://example.com/%zz").error.kind, OPEN_URL_INVALID)
    assert_equal(check("https://example.com/%00").error.kind, OPEN_URL_INVALID)
    assert_equal(check("mailto:").error.kind, OPEN_URL_INVALID)
    assert_equal(check("tel:+1*2").error.kind, OPEN_URL_INVALID)
    assert_equal(check("tel:+1%2A2").error.kind, OPEN_URL_INVALID)
    assert_equal(check("sms:+1%23?body=x").error.kind, OPEN_URL_INVALID)
    assert_equal(check("/relative/path").error.kind, OPEN_URL_INVALID)


def test_check_unsupported_scheme_names_the_lowercased_scheme() raises:
    var js = check("JavaScript:alert(1)")
    assert_false(js.ok)
    assert_equal(js.error.kind, OPEN_URL_UNSUPPORTED_SCHEME)
    assert_equal(js.error.text, "javascript")
    var file = check("file:///etc/hosts")
    assert_equal(file.error.text, "file")


def test_check_accepts_and_canonicalizes_scheme() raises:
    var checked = check("  HTTPS://Example.com/a  ")
    assert_true(checked.ok)
    assert_equal(checked.url, "https://Example.com/a")
    var sms = check("sms:+14155550101?body=hi")
    assert_true(sms.ok)
    assert_equal(sms.url, "sms:+14155550101?body=hi")


def test_check_href_allows_relative_but_not_scheme_relative() raises:
    var rel = check_href("/notes/42?q=1#top")
    assert_true(rel.ok)
    assert_equal(rel.url, "/notes/42?q=1#top")
    assert_false(check_href("//evil.example/x").ok)


def test_check_http_url_only_takes_absolute_http() raises:
    assert_true(check_http_url("http://example.com").ok)
    var mail = check_http_url("mailto:a@example.com")
    assert_equal(mail.error.kind, OPEN_URL_UNSUPPORTED_SCHEME)
    assert_equal(mail.error.text, "mailto")
    assert_equal(check_http_url("/x").error.kind, OPEN_URL_INVALID)


def test_has_scheme() raises:
    assert_true(has_scheme("mailto:x"))
    assert_false(has_scheme("//host:8080/x"))
    assert_false(has_scheme("/a:b"))
    assert_false(has_scheme("notes?x:y"))


def test_format_failure_log_redacts_by_flag() raises:
    var err = "couldn't open the link: no app opened it"
    assert_equal(
        format_failure_log("https://user:pw@example.com/login?t=1", False, err),
        "rune: open_url(https://example.com/<redacted>): " + err,
    )
    assert_equal(
        format_failure_log("https://user:pw@example.com/login?t=1", True, err),
        "rune: open_url(<redacted>): " + err,
    )


def _with_cp(prefix: String, cp: UInt32, suffix: String) -> String:
    var out = prefix
    out.append(Codepoint(unsafe_unchecked_codepoint=cp))
    out += suffix
    return out^


def test_check_refuses_unicode_whitespace_and_controls() raises:
    # U+00A0 (no-break space), U+0085 (NEL) and U+2003 are Rust `is_whitespace`; U+0080 is `is_control`.
    # Interior only: a trailing one is trimmed first, as in Rust.
    assert_equal(check(_with_cp("https://a.example/", 0xA0, "x")).error.kind, OPEN_URL_INVALID)
    assert_equal(check(_with_cp("https://a.example/x", 0x85, "y")).error.kind, OPEN_URL_INVALID)
    assert_equal(check(_with_cp("https://a.example/", 0x2003, "x")).error.kind, OPEN_URL_INVALID)
    assert_equal(check(_with_cp("https://a.example/", 0x80, "")).error.kind, OPEN_URL_INVALID)
    assert_equal(
        redact_url_for_log(_with_cp("https://bad", 0x2003, "host.example/x")),
        "<redacted>",
    )


def test_check_trims_unicode_whitespace_and_keeps_other_utf8() raises:
    var lead = check(_with_cp("", 0x3000, "https://example.com"))
    assert_true(lead.ok)
    assert_equal(lead.url, "https://example.com")
    var trail = check(_with_cp("https://example.com/", 0x2028, ""))
    assert_true(trail.ok)
    assert_equal(trail.url, "https://example.com/")
    # A non-whitespace code point (u-umlaut) in the path is not refused.
    assert_true(check(_with_cp("https://example.com/", 0xFC, "")).ok)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
