# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/tests/whatwg.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 3986 and WHATWG URL Standard conformance tests: parsing, authority, IP hosts, joins."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_url.error import ParseError, parse_error_display
from rune_url.host import Host, host_display
from rune_url.lib import default_port_for_scheme, join, parse, parse_with_base
from rune_url.url import Url, origin_ascii


def opt(o: Optional[String]) -> String:
    if o:
        return o.value().copy()
    return "<none>"


def pn(o: Optional[UInt16]) -> String:
    if o:
        return String(Int(o.value()))
    return "<none>"


def host_text(u: Url) -> String:
    var h = u.host_value()
    if h:
        return host_display(h.value())
    return "<none>"


def perr(input: String) -> String:
    """Error name of parse(input), or "OK"."""
    try:
        _ = parse(input)
        return "OK"
    except e:
        return String(e)


def jerr(base: Url, input: String) -> String:
    try:
        _ = join(base, input)
        return "OK"
    except e:
        return String(e)


def check_special(
    input: String, expected: String, scheme: String, port: String, known: String
) raises:
    var url = parse(input)
    assert_equal(url.serialization, expected)
    assert_equal(url.scheme(), scheme)
    assert_equal(pn(url.port), port)
    assert_equal(pn(url.port_or_known_default()), known)
    assert_true(url.has_authority())
    assert_true(url.has_host())
    assert_false(url.cannot_be_a_base())


def test_special_schemes_and_default_ports() raises:
    check_special("http://EXAMPLE.COM:80/a", "http://example.com/a", "http", "<none>", "80")
    check_special("HTTP://Example.Com:0080", "http://example.com/", "http", "<none>", "80")
    check_special("http://example.com:8080", "http://example.com:8080/", "http", "8080", "8080")
    check_special("http://example.com:/x", "http://example.com/x", "http", "<none>", "80")
    check_special("http://example.com:0/x", "http://example.com:0/x", "http", "0", "0")
    check_special("https://example.com:443/x", "https://example.com/x", "https", "<none>", "443")
    check_special("https://example.com:8443/x", "https://example.com:8443/x", "https", "8443", "8443")
    check_special("ws://example.com:80/sock", "ws://example.com/sock", "ws", "<none>", "80")
    check_special("wss://example.com:443/sock", "wss://example.com/sock", "wss", "<none>", "443")
    check_special("ftp://example.com:21/pub", "ftp://example.com/pub", "ftp", "<none>", "21")
    check_special("ftp://example.com:2121/pub", "ftp://example.com:2121/pub", "ftp", "2121", "2121")
    assert_equal(pn(default_port_for_scheme("http")), "80")
    assert_equal(pn(default_port_for_scheme("https")), "443")
    assert_equal(pn(default_port_for_scheme("ws")), "80")
    assert_equal(pn(default_port_for_scheme("wss")), "443")
    assert_equal(pn(default_port_for_scheme("ftp")), "21")
    assert_equal(pn(default_port_for_scheme("file")), "<none>")
    assert_equal(pn(default_port_for_scheme("custom")), "<none>")


def test_non_special_and_opaque_urls() raises:
    var mail = parse("MAILTO:user@example.com?subject=hi#top")
    assert_equal(mail.serialization, "mailto:user@example.com?subject=hi#top")
    assert_equal(mail.scheme(), "mailto")
    assert_true(mail.cannot_be_a_base())
    assert_false(mail.has_authority())
    assert_false(mail.has_host())
    assert_equal(host_text(mail), "<none>")
    assert_equal(opt(mail.host_str()), "<none>")
    assert_equal(mail.path(), "user@example.com")
    assert_false(Bool(mail.path_segments()))
    assert_equal(opt(mail.query()), "subject=hi")
    assert_equal(opt(mail.fragment()), "top")
    assert_equal(join(mail, "#next").serialization, "mailto:user@example.com?subject=hi#next")
    assert_equal(jerr(mail, "other"), "RelativeUrlWithCannotBeABaseBase")

    var data = parse("data:text/plain;base64,SGVsbG8=")
    assert_true(data.cannot_be_a_base())
    assert_equal(data.path(), "text/plain;base64,SGVsbG8=")

    var empty_opaque = parse("foo:")
    assert_true(empty_opaque.cannot_be_a_base())
    assert_equal(empty_opaque.path(), "")

    var custom_auth = parse("custom+v1://OpaqueHost:9000/a/b")
    assert_false(custom_auth.cannot_be_a_base())
    assert_true(custom_auth.has_authority())
    assert_equal(custom_auth.scheme(), "custom+v1")
    assert_equal(opt(custom_auth.host_str()), "OpaqueHost")
    assert_equal(pn(custom_auth.port), "9000")
    assert_equal(custom_auth.path(), "/a/b")

    var custom_empty_path = parse("foo://bar")
    assert_equal(custom_empty_path.serialization, "foo://bar")
    assert_equal(custom_empty_path.path(), "")

    var custom_empty_host = parse("foo:///a/b")
    assert_true(custom_empty_host.has_authority())
    assert_false(custom_empty_host.has_host())
    assert_equal(custom_empty_host.path(), "/a/b")

    var custom_no_auth = parse("foo:/a/b")
    assert_false(custom_no_auth.has_authority())
    assert_false(custom_no_auth.has_host())
    assert_false(custom_no_auth.cannot_be_a_base())
    assert_equal(custom_no_auth.path(), "/a/b")

    var opaque_pct = parse("foo://opaque%20host")
    assert_equal(opt(opaque_pct.host_str()), "opaque%20host")

    var dot_escaped = parse("foo:/.//a")
    assert_equal(dot_escaped.serialization, "foo:/.//a")
    assert_equal(dot_escaped.path(), "//a")
    var segs = dot_escaped.path_segments()
    assert_equal(len(segs.value()), 2)
    assert_equal(segs.value()[0], "")
    assert_equal(segs.value()[1], "a")
    assert_false(dot_escaped.has_authority())

    # Opaque path encodes trailing ASCII space before '?' or '#' per WHATWG URL 4.3.
    assert_equal(parse("data:x ?q").serialization, "data:x%20?q")
    assert_equal(parse("data:x #f").serialization, "data:x%20#f")
    assert_equal(parse("data:x y?q").serialization, "data:x y?q")
    assert_equal(parse("data:x  ?q").serialization, "data:x %20?q")

    # Non-special query does not encode single quote; special query does.
    assert_equal(opt(parse("foo://bar?a='1'").query()), "a='1'")
    assert_equal(opt(parse("https://example.com/?a='1'").query()), "a=%271%27")


def test_credentials_and_authority() raises:
    var full = parse("https://alice:s3cr3t@example.com:8443/p")
    assert_equal(full.username(), "alice")
    assert_equal(opt(full.password()), "s3cr3t")
    assert_equal(full.authority(), "alice:s3cr3t@example.com:8443")

    var user_only = parse("https://alice@example.com/p")
    assert_equal(user_only.username(), "alice")
    assert_equal(opt(user_only.password()), "<none>")
    assert_equal(user_only.serialization, "https://alice@example.com/p")

    var empty_pw = parse("https://alice:@example.com/p")
    assert_equal(empty_pw.username(), "alice")
    assert_equal(opt(empty_pw.password()), "<none>")
    assert_equal(empty_pw.serialization, "https://alice@example.com/p")

    var pw_only = parse("https://:secret@example.com/p")
    assert_equal(pw_only.username(), "")
    assert_equal(opt(pw_only.password()), "secret")
    assert_equal(pw_only.serialization, "https://:secret@example.com/p")

    var empty_creds = parse("https://@example.com/p")
    assert_equal(empty_creds.username(), "")
    assert_equal(opt(empty_creds.password()), "<none>")
    assert_equal(empty_creds.serialization, "https://example.com/p")

    var multi_at = parse("https://a@b:p@ss@example.com/")
    assert_equal(multi_at.serialization, "https://a%40b:p%40ss@example.com/")
    assert_equal(multi_at.username(), "a%40b")
    assert_equal(opt(multi_at.password()), "p%40ss")

    var encoded_user = parse("https://user name:p%2Fw@example.com/")
    assert_equal(encoded_user.username(), "user%20name")
    assert_equal(opt(encoded_user.password()), "p%2Fw")
    var encoded_pw = parse("https://example.com/")
    from rune_url.mutate import set_password

    set_password(encoded_pw, Optional[String]("p/w"))
    assert_equal(opt(encoded_pw.password()), "p%2Fw")


def test_whitespace_and_control_stripping() raises:
    var url = parse(" \x00\x1fhttps://ex\tam\nple.co\rm/pa\tth?q=1\n#f\r ")
    assert_equal(url.serialization, "https://example.com/path?q=1#f")

    var backslashes = parse("https:\\\\example.com\\a\\b")
    assert_equal(backslashes.serialization, "https://example.com/a/b")

    var extra_slashes = parse("http:////example.com/x")
    assert_equal(extra_slashes.serialization, "http://example.com/x")

    var missing_slashes = parse("http:example.com/x")
    assert_equal(missing_slashes.serialization, "http://example.com/x")


def check_ipv4(input: String, expected_host: String, expected: String) raises:
    var url = parse(input)
    assert_equal(host_text(url), expected_host, input)
    assert_equal(opt(url.domain()), "<none>", input)
    assert_equal(url.serialization, expected)


def test_ipv4_parsing_and_normalization() raises:
    check_ipv4("http://127.0.0.1/", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://127.0.0.1./", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://127.1/", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://1.2.65535/", "1.2.255.255", "http://1.2.255.255/")
    check_ipv4("http://2130706433/", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://0x7f000001/", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://0X7F.0x00.0X00.0x01/", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://0177.0.0.1/", "127.0.0.1", "http://127.0.0.1/")
    check_ipv4("http://0x/", "0.0.0.0", "http://0.0.0.0/")
    check_ipv4("http://0/", "0.0.0.0", "http://0.0.0.0/")
    check_ipv4("http://00/", "0.0.0.0", "http://0.0.0.0/")
    check_ipv4("http://0xffffffff/", "255.255.255.255", "http://255.255.255.255/")
    check_ipv4("http://%31%32%37.0.0.1/", "127.0.0.1", "http://127.0.0.1/")

    var invalid = List[String]()
    invalid.append("http://256.0.0.1/")
    invalid.append("http://1.2.65536/")
    invalid.append("http://1.2.3.4.5/")
    invalid.append("http://0177.0.0.08/")
    invalid.append("http://0x100000000/")
    invalid.append("http://4294967296/")
    invalid.append("http://example.123/")
    invalid.append("http://example.99999999999999999999999/")
    invalid.append("http://0xgg.1/")
    invalid.append("http://127.0.0.0x100/")
    for i in range(len(invalid)):
        assert_equal(perr(invalid[i]), "InvalidIpv4Address", invalid[i])


def check_ipv6(input: String, expected: String) raises:
    var url = parse(input)
    assert_true(host_text(url).startswith("["), input)
    assert_equal(opt(url.domain()), "<none>", input)
    assert_equal(url.serialization, expected, input)


def test_ipv6_parsing_compression_and_embedded_ipv4() raises:
    check_ipv6("http://[::]/", "http://[::]/")
    check_ipv6("http://[0:0:0:0:0:0:0:0]/", "http://[::]/")
    check_ipv6("http://[::1]:8080/", "http://[::1]:8080/")
    check_ipv6("http://[2001:0DB8:0000:0000:0000:0000:0000:0001]/", "http://[2001:db8::1]/")
    check_ipv6("http://[2001:db8:0:1:1:1:1:1]/", "http://[2001:db8:0:1:1:1:1:1]/")
    check_ipv6("http://[2001:db8:0:0:1:0:0:1]/", "http://[2001:db8::1:0:0:1]/")
    check_ipv6("http://[2001:0:0:1:0:0:0:1]/", "http://[2001:0:0:1::1]/")
    check_ipv6("http://[2001:db8::]/", "http://[2001:db8::]/")
    check_ipv6("http://[::ffff:192.0.2.128]/", "http://[::ffff:c000:280]/")
    check_ipv6("http://[1:2:3:4:5:6:192.0.2.1]/", "http://[1:2:3:4:5:6:c000:201]/")
    check_ipv6("foo://[::1]/non-special", "foo://[::1]/non-special")
    assert_equal(host_text(parse("http://[::1]:8080/")), "[::1]")

    var invalid = List[String]()
    invalid.append("http://[]/")
    invalid.append("http://[::1/")
    invalid.append("http://[:1]/")
    invalid.append("http://[1:]/")
    invalid.append("http://[:::]/")
    invalid.append("http://[1::2::3]/")
    invalid.append("http://[1:2:3:4:5:6:7]/")
    invalid.append("http://[1:2:3:4:5:6:7:8:9]/")
    invalid.append("http://[12345::]/")
    invalid.append("http://[::ffff:192.0.2.256]/")
    invalid.append("http://[::ffff:01.0.2.1]/")
    invalid.append("http://[::ffff:192.0.2]/")
    invalid.append("http://[::ffff:192.0.2.1.5]/")
    invalid.append("http://[1:2:3:4:5:6:7:192.0.2.1]/")
    for i in range(len(invalid)):
        assert_equal(perr(invalid[i]), "InvalidIpv6Address", invalid[i])


def test_dot_segments_and_rfc3986_relative_joins() raises:
    var base = parse("http://a/b/c/d;p?q")
    var rel = List[String]()
    var want = List[String]()
    rel.append("g:h"); want.append("g:h")
    rel.append("g"); want.append("http://a/b/c/g")
    rel.append("./g"); want.append("http://a/b/c/g")
    rel.append("g/"); want.append("http://a/b/c/g/")
    rel.append("/g"); want.append("http://a/g")
    rel.append("//g"); want.append("http://g/")
    rel.append("?y"); want.append("http://a/b/c/d;p?y")
    rel.append("g?y"); want.append("http://a/b/c/g?y")
    rel.append("#s"); want.append("http://a/b/c/d;p?q#s")
    rel.append("g#s"); want.append("http://a/b/c/g#s")
    rel.append("g?y#s"); want.append("http://a/b/c/g?y#s")
    rel.append(";x"); want.append("http://a/b/c/;x")
    rel.append("g;x"); want.append("http://a/b/c/g;x")
    rel.append("g;x?y#s"); want.append("http://a/b/c/g;x?y#s")
    rel.append(""); want.append("http://a/b/c/d;p?q")
    rel.append("."); want.append("http://a/b/c/")
    rel.append("./"); want.append("http://a/b/c/")
    rel.append(".."); want.append("http://a/b/")
    rel.append("../"); want.append("http://a/b/")
    rel.append("../g"); want.append("http://a/b/g")
    rel.append("../.."); want.append("http://a/")
    rel.append("../../"); want.append("http://a/")
    rel.append("../../g"); want.append("http://a/g")
    rel.append("../../../g"); want.append("http://a/g")
    rel.append("/./g"); want.append("http://a/g")
    rel.append("/../g"); want.append("http://a/g")
    rel.append("g."); want.append("http://a/b/c/g.")
    rel.append(".g"); want.append("http://a/b/c/.g")
    rel.append("g.."); want.append("http://a/b/c/g..")
    rel.append("..g"); want.append("http://a/b/c/..g")
    rel.append("./../g"); want.append("http://a/b/g")
    rel.append("./g/."); want.append("http://a/b/c/g/")
    rel.append("g/./h"); want.append("http://a/b/c/g/h")
    rel.append("g/../h"); want.append("http://a/b/c/h")
    rel.append("http:g"); want.append("http://a/b/c/g")
    rel.append("https:g"); want.append("https://g/")
    rel.append("%2e/g"); want.append("http://a/b/c/g")
    rel.append("%2E%2e/g"); want.append("http://a/b/g")
    rel.append(".%2e/g"); want.append("http://a/b/g")
    rel.append("%2e./g"); want.append("http://a/b/g")
    for i in range(len(rel)):
        assert_equal(join(base, rel[i]).serialization, want[i], rel[i])

    var with_frag = parse("https://example.com/a/b?x=1#old")
    assert_equal(join(with_frag, "").serialization, "https://example.com/a/b?x=1")
    assert_equal(parse_with_base("c", Optional[Url](with_frag.copy())).serialization, "https://example.com/a/c")


def test_invalid_urls() raises:
    assert_equal(perr(""), "RelativeUrlWithoutBase")
    assert_equal(perr("/relative"), "RelativeUrlWithoutBase")
    assert_equal(perr("://example.com"), "RelativeUrlWithoutBase")
    assert_equal(perr("1http://example.com"), "RelativeUrlWithoutBase")
    assert_equal(perr("http://"), "EmptyHost")
    assert_equal(perr("http:///"), "EmptyHost")
    assert_equal(perr("http://:80/"), "EmptyHost")
    assert_equal(perr("foo://:80/"), "EmptyHost")
    assert_equal(perr("http://user@/"), "EmptyHost")
    assert_equal(perr("http://example.com:65536/"), "InvalidPort")
    assert_equal(perr("http://example.com:abc/"), "InvalidPort")
    assert_equal(perr("http://example.com:80:80/"), "InvalidPort")
    assert_equal(perr("http://exa mple.com/"), "InvalidDomainCharacter")
    assert_equal(perr("http://foo%2Fbar/"), "InvalidDomainCharacter")
    assert_equal(perr("http://foo%25bar/"), "InvalidDomainCharacter")
    assert_equal(perr("foo://bad host/"), "InvalidDomainCharacter")
    assert_equal(perr("http://caf\u00e9.example/"), "IdnaError")
    from rune_url.host import parse_host

    var bad_host_ok = True
    try:
        _ = parse_host("bad host", False)
        bad_host_ok = False
    except e:
        assert_equal(String(e), "InvalidDomainCharacter")
    assert_true(bad_host_ok)
    assert_equal(host_display(parse_host("ok%20host", True)), "ok%20host")
    assert_equal(parse_error_display(ParseError.EmptyHost), "empty host")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
