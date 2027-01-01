# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/open_url.rs (inline test
# `redact_url_for_log_splits_backslash_and_validates_authority`), copyright (c) 2026 Anomaly, MIT License.
"""Tests for the log redaction of rune_el open_url (step 121.2): `redact_url_for_log` and the
failure line `format_failure_log`. Pure string code: no link is opened and no thread is used.
The upstream test `tel_and_sms_rejected_for_image_and_history_urls` needs `check_image_url` and
`check_history_url`, which are not ported yet, so it is left out."""

from std.testing import TestSuite, assert_equal

from rune_el.open_url.mod import format_failure_log, redact_url_for_log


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
        assert_equal(redact_url_for_log(row[0]), row[1])


def test_format_failure_log_omits_redacted_urls() raises:
    assert_equal(
        format_failure_log("https://example.com/secret?token=x", True, "couldn't open the link: no"),
        "rune: open_url(<redacted>): couldn't open the link: no",
    )
    assert_equal(
        format_failure_log("https://user:pw@example.com/a?b=c", False, "empty link"),
        "rune: open_url(https://example.com/<redacted>): empty link",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
